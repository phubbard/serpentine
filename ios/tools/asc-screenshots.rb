#!/usr/bin/env ruby
# frozen_string_literal: true
#
# Upload App Store screenshots to App Store Connect.
#
# Screenshots were hand-uploaded through the web UI until 2026-12-08, which is half of why the set
# went eleven weeks and fourteen ADRs stale: capturing them was scripted, getting them to Apple was
# not, so "the screenshot ships with the feature" had no path to actually ship on.
#
#   ios/tools/asc-screenshots.rb --platform IOS --list
#   ios/tools/asc-screenshots.rb --platform IOS --set APP_IPHONE_67 --dir AppStore/screenshots/6.9/upload
#   ios/tools/asc-screenshots.rb --platform MAC_OS --set APP_DESKTOP --dir AppStore/screenshots/mac/upload
#
# Files upload in filename order, which is why they are named 01-, 02-, … — that order is the
# order a customer scrolls them in, and it is set explicitly at the end rather than left to
# whatever order the uploads happened to finish in.
#
# --replace empties the set first. Without it an existing set is left alone and the script says so,
# because re-uploading the same images silently doubles them in the listing.
#
# Pure Ruby stdlib — no gems. ES256 JWT minted with OpenSSL, as in set-testflight-notes.rb.
# It only ever touches a version in PREPARE_FOR_SUBMISSION: a live listing is not ours to edit.

require 'base64'
require 'digest'
require 'json'
require 'net/http'
require 'openssl'
require 'optparse'
require 'uri'

API_HOST = 'api.appstoreconnect.apple.com'

opts = { platform: 'IOS', locale: 'en-US' }
OptionParser.new do |o|
  o.banner = 'Usage: asc-screenshots.rb --platform IOS [--list | --set TYPE --dir PATH]'
  o.on('--platform NAME', 'IOS or MAC_OS (default IOS)') { |v| opts[:platform] = v.upcase }
  o.on('--locale CODE', 'default en-US') { |v| opts[:locale] = v }
  o.on('--set TYPE', 'screenshot display type, e.g. APP_IPHONE_67') { |v| opts[:set] = v }
  o.on('--dir PATH', 'directory of images, uploaded in filename order') { |v| opts[:dir] = v }
  o.on('--replace', 'delete what is in the set first') { opts[:replace] = true }
  o.on('--list', 'show the listing and exit') { opts[:list] = true }
  o.on('--key-id ID') { |v| opts[:key_id] = v }
  o.on('--issuer ID') { |v| opts[:issuer] = v }
  o.on('--app-id ID') { |v| opts[:app_id] = v }
end.parse!

# Credentials come from the gitignored local xcconfig, like every other Apple tool here.
XCCONFIG = File.expand_path('../Serpentine.local.xcconfig', __dir__)
if File.exist?(XCCONFIG)
  File.readlines(XCCONFIG, encoding: 'UTF-8').each do |line|
    next if line.strip.start_with?('//') || !line.include?('=')

    k, v = line.split('=', 2)
    val = v.split('//').first.to_s.strip
    case k.strip
    when 'APP_STORE_KEY_ID' then opts[:key_id] ||= val
    when 'APP_STORE_ISSUER_ID' then opts[:issuer] ||= val
    when 'ASC_APP_ID' then opts[:app_id] ||= val
    end
  end
end
# The app id is not a secret and lives in the Makefile, not the gitignored xcconfig — mirror its
# default so the script works standalone as well as through `make`.
opts[:app_id] ||= '6813768490'
%i[key_id issuer app_id].each do |k|
  abort "error: missing #{k} (set it in ios/Serpentine.local.xcconfig or pass --#{k.to_s.tr('_', '-')})" if opts[k].to_s.empty?
end
P8 = File.expand_path("~/.appstoreconnect/private_keys/AuthKey_#{opts[:key_id]}.p8")
abort "error: no private key at #{P8}" unless File.exist?(P8)

# --- JWT -------------------------------------------------------------------
def b64url(bytes) = Base64.urlsafe_encode64(bytes).delete('=')

# OpenSSL signs to a DER SEQUENCE { INTEGER r, INTEGER s }; JOSE wants raw r||s, 32 bytes each.
def der_to_jose(der)
  seq = OpenSSL::ASN1.decode(der)
  seq.value[0].value.to_s(2).rjust(32, "\x00") + seq.value[1].value.to_s(2).rjust(32, "\x00")
end

def mint_jwt(key_id:, issuer:, p8_path:)
  now = Time.now.to_i
  signing_input = "#{b64url(JSON.dump(alg: 'ES256', kid: key_id, typ: 'JWT'))}." \
                  "#{b64url(JSON.dump(iss: issuer, iat: now, exp: now + 1100, aud: 'appstoreconnect-v1'))}"
  key = OpenSSL::PKey.read(File.read(p8_path))
  "#{signing_input}.#{b64url(der_to_jose(key.sign(OpenSSL::Digest.new('SHA256'), signing_input)))}"
end

TOKEN = mint_jwt(key_id: opts[:key_id], issuer: opts[:issuer], p8_path: P8)

# --- API -------------------------------------------------------------------
def api(method, path, body: nil, allow: [])
  uri = URI(path.start_with?('http') ? path : "https://#{API_HOST}#{path}")
  http = Net::HTTP.new(uri.host, 443)
  http.use_ssl = true
  http.read_timeout = 180
  req = { get: Net::HTTP::Get, post: Net::HTTP::Post, patch: Net::HTTP::Patch,
          delete: Net::HTTP::Delete }[method].new(uri)
  req['Authorization'] = "Bearer #{TOKEN}"
  if body
    req['Content-Type'] = 'application/json'
    req.body = JSON.dump(body)
  end
  res = http.request(req)
  code = res.code.to_i
  return nil if allow.include?(code)
  unless code < 300
    detail = begin
      JSON.parse(res.body)['errors'].map { |e| "#{e['title']}: #{e['detail']}" }.join("\n  ")
    rescue StandardError
      res.body.to_s[0, 500]
    end
    abort "error: #{method.to_s.upcase} #{path} -> #{code}\n  #{detail}"
  end
  # A 204 (the ordering PATCH, a DELETE) has no body at all, and Net::HTTP gives nil rather than "".
  res.body.nil? || res.body.empty? ? {} : JSON.parse(res.body)
end

# One upload operation as ASC describes it: a byte range of the file, to a signed URL, with
# headers Apple supplies. These go straight to Apple's storage and carry no Authorization.
def run_upload(op, bytes)
  uri = URI(op['url'])
  http = Net::HTTP.new(uri.host, uri.port)
  http.use_ssl = uri.scheme == 'https'
  http.read_timeout = 300
  req = (op['method'].to_s.upcase == 'PUT' ? Net::HTTP::Put : Net::HTTP::Post).new(uri)
  (op['requestHeaders'] || []).each { |h| req[h['name']] = h['value'] }
  req.body = bytes[op['offset'], op['length']]
  res = http.request(req)
  abort "error: upload chunk -> #{res.code}\n#{res.body.to_s[0, 400]}" unless res.code.to_i < 300
end

# --- find the editable version ---------------------------------------------
EDITABLE = %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED METADATA_REJECTED
              WAITING_FOR_REVIEW INVALID_BINARY].freeze

versions = api(:get, "/v1/apps/#{opts[:app_id]}/appStoreVersions?limit=20")['data']
version = versions.find do |v|
  a = v['attributes']
  a['platform'] == opts[:platform] && EDITABLE.include?(a['appStoreState'] || a['appVersionState'])
end
abort "error: no editable #{opts[:platform]} version found" unless version
state = version.dig('attributes', 'appStoreState') || version.dig('attributes', 'appVersionState')

locs = api(:get, "/v1/appStoreVersions/#{version['id']}/appStoreVersionLocalizations?limit=50")['data']
loc = locs.find { |l| l.dig('attributes', 'locale') == opts[:locale] }
abort "error: no #{opts[:locale]} localization" unless loc

sets = api(:get, "/v1/appStoreVersionLocalizations/#{loc['id']}/appScreenshotSets?limit=50")['data']

if opts[:list] || opts[:set].nil?
  puts "#{opts[:platform]} #{version.dig('attributes', 'versionString')} (#{state}), #{opts[:locale]}"
  if sets.empty?
    puts '  no screenshot sets'
  else
    sets.each do |s|
      shots = api(:get, "/v1/appScreenshotSets/#{s['id']}/appScreenshots?limit=20")['data']
      names = shots.map { |x| x.dig('attributes', 'fileName') }
      puts format('  %-26s %d  %s', s.dig('attributes', 'screenshotDisplayType'), shots.length, names.join(' '))
    end
  end
  exit 0
end

abort 'error: --set needs --dir' if opts[:dir].nil?
dir = File.expand_path(opts[:dir], File.expand_path('..', __dir__))
files = Dir.glob(File.join(dir, '*.{jpg,jpeg,png}')).sort
abort "error: no images in #{dir}" if files.empty?
abort "error: ASC takes at most 10 screenshots per set; #{dir} has #{files.length}" if files.length > 10

set = sets.find { |s| s.dig('attributes', 'screenshotDisplayType') == opts[:set] }
if set
  existing = api(:get, "/v1/appScreenshotSets/#{set['id']}/appScreenshots?limit=20")['data']
  if existing.any? && !opts[:replace]
    abort "error: #{opts[:set]} already holds #{existing.length} screenshot(s). " \
          'Re-uploading would add to them, not replace them — pass --replace if that is what you mean.'
  end
  existing.each do |s|
    api(:delete, "/v1/appScreenshots/#{s['id']}")
    puts "  removed #{s.dig('attributes', 'fileName')}"
  end
else
  set = api(:post, '/v1/appScreenshotSets', body: {
              data: { type: 'appScreenshotSets',
                      attributes: { screenshotDisplayType: opts[:set] },
                      relationships: { appStoreVersionLocalization: {
                        data: { type: 'appStoreVersionLocalizations', id: loc['id'] }
                      } } }
            })['data']
  puts "  created set #{opts[:set]}"
end

ids = []
files.each do |path|
  bytes = File.binread(path)
  name = File.basename(path)
  # Reserve: ASC answers with the byte ranges and signed URLs to push to.
  shot = api(:post, '/v1/appScreenshots', body: {
               data: { type: 'appScreenshots',
                       attributes: { fileSize: bytes.bytesize, fileName: name },
                       relationships: { appScreenshotSet: {
                         data: { type: 'appScreenshotSets', id: set['id'] }
                       } } }
             })['data']
  (shot.dig('attributes', 'uploadOperations') || []).each { |op| run_upload(op, bytes) }
  # Commit. The checksum is how Apple decides the bytes arrived intact; without it the asset
  # sits in UPLOAD_COMPLETE forever and never becomes usable.
  api(:patch, "/v1/appScreenshots/#{shot['id']}", body: {
        data: { type: 'appScreenshots', id: shot['id'],
                attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) } }
      })
  ids << shot['id']
  puts "  uploaded #{name} (#{(bytes.bytesize / 1024.0).round} KB)"
end

# Order is the order a customer scrolls them in, so set it rather than inheriting upload order.
api(:patch, "/v1/appScreenshotSets/#{set['id']}/relationships/appScreenshots", body: {
      data: ids.map { |id| { type: 'appScreenshots', id: id } }
    })

# Assets are processed asynchronously; a FAILED one looks fine until the listing refuses to submit.
puts '  waiting for Apple to process…'
deadline = Time.now + 180
loop do
  shots = api(:get, "/v1/appScreenshotSets/#{set['id']}/appScreenshots?limit=20")['data']
  states = shots.map { |s| s.dig('attributes', 'assetDeliveryState', 'state') }
  bad = shots.select { |s| s.dig('attributes', 'assetDeliveryState', 'state') == 'FAILED' }
  if bad.any?
    bad.each do |s|
      errs = s.dig('attributes', 'assetDeliveryState', 'errors') || []
      warn "  FAILED #{s.dig('attributes', 'fileName')}: #{errs.map { |e| e['description'] }.join('; ')}"
    end
    abort 'error: Apple rejected one or more screenshots'
  end
  break if states.all? { |s| s == 'COMPLETE' }
  break if Time.now > deadline

  sleep 3
end

final = api(:get, "/v1/appScreenshotSets/#{set['id']}/appScreenshots?limit=20")['data']
puts "  #{opts[:set]}: #{final.length} screenshot(s), " \
     "#{final.map { |s| s.dig('attributes', 'assetDeliveryState', 'state') }.uniq.join('/')}"
