#!/usr/bin/env ruby
# frozen_string_literal: true

# tools/asc-release-prep.rb
#
# Fill in the App Store Connect fields that gate a 1.0 submission, so the only
# things left for a human are the two that genuinely cannot be scripted.
#
# WHAT THIS DOES NOT DO, and why:
#
#   App Privacy ("nutrition labels").  Not in the v1 API at all — appDataUsages,
#   appDataUsages?filter[app], and appDataUsagesPublishState all 404 (measured
#   2026-12-24).  It has to be filled in the ASC web UI.  For this app it is also
#   the single most consequential form on the listing, because "Data Not
#   Collected" IS the product's claim (CLAUDE.md principle 1), so having a human
#   tick those boxes deliberately is arguably correct rather than a limitation.
#
#   Submitting for review.  reviewSubmissions exists and would work, but pressing
#   send on a store submission is not a thing a script should do on its own.
#
# DRY RUN IS THE DEFAULT.  Nothing is written without --apply.  Every operation
# reads current state first and skips what already matches, so re-running is
# safe and a half-finished run can just be run again.
#
# The ES256 JWT block below is duplicated from set-testflight-notes.rb rather
# than extracted into a shared file: that script is release-critical and is run
# during the narrow window where nothing else may touch the repo (CLAUDE.md), so
# refactoring it to add a second caller is a bad trade for ~25 lines.
#
# Usage:
#   ruby tools/asc-release-prep.rb                        # dry run, all ops
#   ruby tools/asc-release-prep.rb --apply                 # write them
#   ruby tools/asc-release-prep.rb --only attach-build --build 162 --apply
#
# Config comes from Serpentine.local.xcconfig (gitignored, already holds the ASC
# keys).  Review-contact details are read from there too — they are personal data
# and must not land in the repo:
#
#   ASC_REVIEW_FIRST  = Paul
#   ASC_REVIEW_LAST   = Hubbard
#   ASC_REVIEW_EMAIL  = you@example.net
#   ASC_REVIEW_PHONE  = +1 555 0100
#
# Env overrides all of these.  The script never invents a contact detail: if one
# is missing it says which and skips that operation.

require 'openssl'
require 'json'
require 'base64'
require 'net/http'
require 'uri'
require 'optparse'

API_HOST = 'api.appstoreconnect.apple.com'
APP_ID   = '6813768490' # Serpentine EV
HERE     = File.expand_path('..', __dir__)

OPS = %w[review-details age-rating secondary-category attach-build version-string copyright].freeze

opts = {
  apply: false,
  only: nil,
  build: nil,
  version: nil,
  secondary: nil,
  # Age-rating answers for the questions ASC still has as null.  Both are shown
  # in the dry run before anything is written, because a rating declaration is a
  # statement to Apple about the app, not a config value.
  #
  #   sharedLocation         — does the app share the user's location WITH OTHER
  #                            USERS?  No: Serpentine has no social features at
  #                            all.  Coordinates go to one server to compute a
  #                            route and are never published or shared.
  #   datingAndRelationships — no such feature exists.
  #
  # The other three nulls are left alone on purpose: kidsAgeBand applies only to
  # the Kids category, gracRatingClassificationNumber is a Korean rating number
  # we do not have, and developerAgeRatingInfoUrl is optional.
  shared_location: false,
  dating: false
}

OptionParser.new do |o|
  o.banner = 'usage: asc-release-prep.rb [options]'
  o.on('--apply', 'actually write (default is a dry run)') { opts[:apply] = true }
  o.on('--only OP', "one of: #{OPS.join(', ')}") { |v| opts[:only] = v }
  o.on('--build N', 'build number to attach to the 1.0 records') { |v| opts[:build] = v }
  o.on('--version V', 'set the version string (e.g. 1.0.0 — ADR-052)') { |v| opts[:version] = v }
  o.on('--copyright C', 'e.g. "2026 Paul Hubbard" (blocks Add for Review while empty)') { |v| opts[:copyright] = v }
  o.on('--secondary-category C', 'e.g. TRAVEL, SPORTS, HEALTH_AND_FITNESS') { |v| opts[:secondary] = v }
  o.on('--shared-location BOOL', 'age rating: shares location with other users') { |v| opts[:shared_location] = (v == 'true') }
  o.on('--dating BOOL', 'age rating: dating and relationships features') { |v| opts[:dating] = (v == 'true') }
  o.on('-h', '--help') { puts o; exit 0 }
end.parse!

if opts[:only] && !OPS.include?(opts[:only])
  abort "error: --only must be one of: #{OPS.join(', ')}"
end

# ---------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------
def xcconfig(path)
  return {} unless File.exist?(path)
  File.readlines(path, encoding: 'UTF-8').each_with_object({}) do |line, h|
    next if line.strip.start_with?('//')
    h[Regexp.last_match(1)] = Regexp.last_match(2).strip if line =~ /^\s*([A-Z_0-9]+)\s*=\s*(.+?)\s*(\/\/.*)?$/
  end
end

CFG = xcconfig(File.join(HERE, 'Serpentine.local.xcconfig'))
def cfg(key) = (ENV[key] && !ENV[key].empty? ? ENV[key] : CFG[key])

KEY_ID = cfg('APP_STORE_KEY_ID') or abort 'error: APP_STORE_KEY_ID not found'
ISSUER = cfg('APP_STORE_ISSUER_ID') or abort 'error: APP_STORE_ISSUER_ID not found'
P8     = File.expand_path("~/.appstoreconnect/private_keys/AuthKey_#{KEY_ID}.p8")
abort "error: no private key at #{P8}" unless File.exist?(P8)

# ---------------------------------------------------------------------
# JWT + API
# ---------------------------------------------------------------------
def b64url(s) = Base64.urlsafe_encode64(s).delete('=')

def der_to_jose(der)
  OpenSSL::ASN1.decode(der).value.map { |v| v.value.to_s(2).rjust(32, "\x00") }.join
end

def mint_jwt
  now = Time.now.to_i
  si = "#{b64url(JSON.dump(alg: 'ES256', kid: KEY_ID, typ: 'JWT'))}." \
       "#{b64url(JSON.dump(iss: ISSUER, iat: now, exp: now + 1200, aud: 'appstoreconnect-v1'))}"
  key = OpenSSL::PKey.read(File.read(P8))
  "#{si}.#{b64url(der_to_jose(key.sign(OpenSSL::Digest.new('SHA256'), si)))}"
end

TOKEN = mint_jwt

def api(method, path, body: nil, allow_failure: false)
  uri = URI("https://#{API_HOST}#{path}")
  http = Net::HTTP.new(uri.host, 443)
  http.use_ssl = true
  req = case method
        when :get   then Net::HTTP::Get.new(uri.request_uri)
        when :post  then Net::HTTP::Post.new(uri.request_uri)
        when :patch then Net::HTTP::Patch.new(uri.request_uri)
        end
  req['Authorization'] = "Bearer #{TOKEN}"
  if body
    req['Content-Type'] = 'application/json'
    req.body = JSON.dump(body)
  end
  res = http.request(req)
  # A 204 (PATCH to a relationship) has no body at all, so res.body is nil, not "".
  # Returning {} for both is right: callers check the HTTP result, not the payload.
  if res.code.to_i.between?(200, 299)
    return {} if res.body.nil? || res.body.empty?
    return JSON.parse(res.body)
  end

  detail = begin
    JSON.parse(res.body)['errors'].map { |e| "#{e['title']}: #{e['detail']}" }.join('; ')
  rescue StandardError
    res.body.to_s[0, 300]
  end
  return nil if allow_failure
  abort "error: #{method.to_s.upcase} #{path} → #{res.code}\n  #{detail}"
end

# ---------------------------------------------------------------------
# Output helpers.  A dry run has to be readable or nobody checks it.
# ---------------------------------------------------------------------
DRY = !opts[:apply]
def head(s) = puts("\n\033[1m#{s}\033[0m")
def ok(s)   = puts("  \033[32m✓\033[0m #{s}")
def skip(s) = puts("  \033[90m·\033[0m #{s}")
def plan(s) = puts("  \033[33m→\033[0m #{s}")
def warn!(s) = puts("  \033[33m⚠\033[0m #{s}")

def change(label, from, to)
  f = from.nil? ? '(unset)' : from.to_s
  plan "#{label}: #{f} → #{to}"
end

OPTS = opts # a method body cannot see a local, and run? is called from one
def run?(op) = OPTS[:only].nil? || OPTS[:only] == op

# ---------------------------------------------------------------------
# Load the 1.0 version records
# ---------------------------------------------------------------------
versions = api(:get, "/v1/apps/#{APP_ID}/appStoreVersions?limit=10")['data'].map do |v|
  { id: v['id'], platform: v['attributes']['platform'], copyright: v['attributes']['copyright'],
    version: v['attributes']['versionString'], state: v['attributes']['appStoreState'] }
end
editable = versions.select { |v| v[:state] == 'PREPARE_FOR_SUBMISSION' }

puts "App Store Connect release prep — #{DRY ? "\033[33mDRY RUN\033[0m (use --apply to write)" : "\033[31mAPPLYING\033[0m"}"
puts "app #{APP_ID}, key #{KEY_ID}"
editable.each { |v| puts "  editable: #{v[:platform]} #{v[:version]} (#{v[:state]})" }
abort 'error: no version in PREPARE_FOR_SUBMISSION; nothing to edit' if editable.empty?

# ---------------------------------------------------------------------
# 1. App Review contact details
# ---------------------------------------------------------------------
if run?('review-details')
  head 'App Review contact details'
  contact = {
    firstName: cfg('ASC_REVIEW_FIRST'), lastName: cfg('ASC_REVIEW_LAST'),
    email: cfg('ASC_REVIEW_EMAIL'), phone: cfg('ASC_REVIEW_PHONE')
  }
  missing = contact.select { |_, v| v.nil? || v.empty? }.keys
  if missing.any?
    warn! "skipping: no #{missing.join(', ')} configured."
    warn! 'Add ASC_REVIEW_FIRST/LAST/EMAIL/PHONE to Serpentine.local.xcconfig'
    warn! '(gitignored — these are personal details and must not enter the repo).'
  else
    editable.each do |v|
      existing = api(:get, "/v1/appStoreVersions/#{v[:id]}/appStoreReviewDetail", allow_failure: true)
      current = existing && existing['data'] ? existing['data'] : nil
      attrs = {
        contactFirstName: contact[:firstName], contactLastName: contact[:lastName],
        contactEmail: contact[:email], contactPhone: contact[:phone],
        demoAccountRequired: false,
        # There is no account and nothing to log into, so reviewers routinely ask
        # what to do with a navigation app they are testing indoors.  Say it here.
        notes: "No account, no sign-in, no demo credentials needed.\n\n" \
               "The app plans motorcycle routes. Location permission is used only to offer " \
               "\"start from where I am\"; you can instead tap the search field and type any " \
               "place name, which works fine in the simulator or indoors.\n\n" \
               "Quickest path to the core feature: open the app, tap a road under \"Famous " \
               "roads\" on the Start screen (no typing, no location permission required), and " \
               "a complete ride is planned and drawn on the map.\n\n" \
               "\"Navigate in Apple Maps\" and \"Navigate in Google Maps\" hand the planned " \
               "stops to those apps; nothing is sent to Google unless that button is tapped."
      }
      if current && attrs.all? { |k, val| current['attributes'][k.to_s] == val }
        skip "#{v[:platform]}: already correct"
        next
      end
      if current
        change "#{v[:platform]} contact", current['attributes']['contactEmail'], contact[:email]
        next if DRY
        api(:patch, "/v1/appStoreReviewDetails/#{current['id']}",
            body: { data: { type: 'appStoreReviewDetails', id: current['id'], attributes: attrs } })
        ok "#{v[:platform]}: updated"
      else
        change "#{v[:platform]} contact", nil, "#{contact[:firstName]} #{contact[:lastName]}"
        next if DRY
        api(:post, '/v1/appStoreReviewDetails',
            body: { data: { type: 'appStoreReviewDetails', attributes: attrs,
                            relationships: { appStoreVersion: { data: { type: 'appStoreVersions', id: v[:id] } } } } })
        ok "#{v[:platform]}: created"
      end
    end
  end
end

# ---------------------------------------------------------------------
# 2. Age rating — only the questions that are genuinely unanswered
# ---------------------------------------------------------------------
if run?('age-rating')
  head 'Age rating'
  info = api(:get, "/v1/apps/#{APP_ID}/appInfos")['data'].first
  decl = api(:get, "/v1/appInfos/#{info['id']}/ageRatingDeclaration")['data']
  attrs = decl['attributes']

  wanted = { 'sharedLocation' => opts[:shared_location], 'datingAndRelationships' => opts[:dating] }
  todo = wanted.reject { |k, val| attrs[k] == val }

  if todo.empty?
    skip 'both answerable questions already set'
  else
    todo.each { |k, val| change k, attrs[k], val }
    unless DRY
      api(:patch, "/v1/ageRatingDeclarations/#{decl['id']}",
          body: { data: { type: 'ageRatingDeclarations', id: decl['id'], attributes: todo } })
      ok "set #{todo.keys.join(', ')}"
    end
  end
  skip 'leaving kidsAgeBand (Kids category only), gracRatingClassificationNumber (Korea) and'
  skip 'developerAgeRatingInfoUrl (optional) unset — all three are correctly null for this app'
end

# ---------------------------------------------------------------------
# 3. Secondary category
# ---------------------------------------------------------------------
if run?('secondary-category')
  head 'Secondary category'
  info = api(:get, "/v1/apps/#{APP_ID}/appInfos?include=primaryCategory,secondaryCategory")
  rec = info['data'].first
  sec = rec['relationships']['secondaryCategory']['data']
  if opts[:secondary].nil?
    if sec
      skip "already #{sec['id']}"
    else
      warn! 'unset, and no --secondary-category given. It is a free second slot in search.'
      warn! 'Plausible for this app: TRAVEL, SPORTS, HEALTH_AND_FITNESS. Your call — a category'
      warn! 'is a positioning decision, so this script will not pick one for you.'
    end
  else
    valid = api(:get, '/v1/appCategories?limit=60')['data'].map { |c| c['id'] }
    abort "error: #{opts[:secondary]} is not a category. Valid: #{valid.sort.join(', ')}" unless valid.include?(opts[:secondary])
    if sec && sec['id'] == opts[:secondary]
      skip "already #{opts[:secondary]}"
    else
      change 'secondary category', sec && sec['id'], opts[:secondary]
      unless DRY
        api(:patch, "/v1/appInfos/#{rec['id']}",
            body: { data: { type: 'appInfos', id: rec['id'],
                            relationships: { secondaryCategory: { data: { type: 'appCategories', id: opts[:secondary] } } } } })
        ok "set to #{opts[:secondary]}"
      end
    end
  end
end

# ---------------------------------------------------------------------
# 4. Attach a build
# ---------------------------------------------------------------------
if run?('attach-build')
  head 'Build attached to the 1.0 records'
  if opts[:build].nil?
    warn! 'no --build given; skipping. (Current state below.)'
    editable.each do |v|
      cur = api(:get, "/v1/appStoreVersions/#{v[:id]}/build", allow_failure: true)
      b = cur && cur['data']
      skip "#{v[:platform]}: #{b ? "build #{b['attributes']['version']}" : 'NONE'}"
    end
  else
    builds = api(:get, "/v1/builds?filter%5Bapp%5D=#{APP_ID}&limit=50&include=preReleaseVersion")
    inc = (builds['included'] || []).each_with_object({}) { |i, h| h[i['id']] = i }
    editable.each do |v|
      match = builds['data'].find do |b|
        pv = b['relationships']['preReleaseVersion']['data']
        b['attributes']['version'] == opts[:build] && pv && inc[pv['id']] &&
          inc[pv['id']]['attributes']['platform'] == v[:platform]
      end
      unless match
        warn! "#{v[:platform]}: no build #{opts[:build]} found for this platform"
        next
      end
      if match['attributes']['processingState'] != 'VALID'
        warn! "#{v[:platform]}: build #{opts[:build]} is #{match['attributes']['processingState']}, not VALID"
        next
      end
      cur = api(:get, "/v1/appStoreVersions/#{v[:id]}/build", allow_failure: true)
      if cur && cur['data'] && cur['data']['id'] == match['id']
        skip "#{v[:platform]}: already build #{opts[:build]}"
        next
      end
      change "#{v[:platform]} build", cur && cur['data'] && cur['data']['attributes']['version'], opts[:build]
      next if DRY
      api(:patch, "/v1/appStoreVersions/#{v[:id]}/relationships/build",
          body: { data: { type: 'builds', id: match['id'] } })
      ok "#{v[:platform]}: attached build #{opts[:build]}"
    end
  end
end

# ---------------------------------------------------------------------
# 5. Version string
# ---------------------------------------------------------------------
if run?('version-string')
  head 'Version string'
  if opts[:version].nil?
    editable.each { |v| skip "#{v[:platform]}: #{v[:version]}" }
    warn! 'no --version given. ADR-052 says GA is 1.0.0.' if editable.any? { |v| v[:version] != '1.0.0' }
  else
    editable.each do |v|
      if v[:version] == opts[:version]
        skip "#{v[:platform]}: already #{opts[:version]}"
        next
      end
      change "#{v[:platform]} version", v[:version], opts[:version]
      next if DRY
      api(:patch, "/v1/appStoreVersions/#{v[:id]}",
          body: { data: { type: 'appStoreVersions', id: v[:id],
                          attributes: { versionString: opts[:version] } } })
      ok "#{v[:platform]}: set to #{opts[:version]}"
    end
  end
end

# ---------------------------------------------------------------------
# 6. Copyright
# ---------------------------------------------------------------------
# ASC refuses "Add for Review" without this and reports it as a page error
# rather than pointing at the field, which in the current layout is on the
# version's own record (appStoreVersions.copyright) and surfaced under
# General -> App Information, not on the product-page editor where the error
# appears. Apple's convention is "<year> <rights holder>", no (c) symbol.
if run?('copyright')
  head 'Copyright'
  want = OPTS[:copyright]
  if want.nil?
    editable.each { |v| skip "#{v[:platform]}: #{v[:copyright] || '(unset — this blocks Add for Review)'}" }
    warn! 'no --copyright given. Apple wants "<year> <rights holder>", e.g. "2026 Paul Hubbard".' if editable.any? { |v| v[:copyright].nil? }
  else
    editable.each do |v|
      if v[:copyright] == want
        skip "#{v[:platform]}: already #{want.inspect}"
        next
      end
      change "#{v[:platform]} copyright", v[:copyright], want.inspect
      next if DRY
      api(:patch, "/v1/appStoreVersions/#{v[:id]}",
          body: { data: { type: 'appStoreVersions', id: v[:id], attributes: { copyright: want } } })
      ok "#{v[:platform]}: set"
    end
  end
end

# ---------------------------------------------------------------------
head 'Still manual, by necessity'
puts '  1. App Privacy ("Data Not Collected"). Not in the v1 API — appDataUsages 404s.'
puts '     ASC → your app → App Privacy. For this app it is the listing that matters most:'
puts '     the privacy claim IS the product (CLAUDE.md principle 1).'
puts '  2. Pressing Submit for Review.'
puts
puts DRY ? "Dry run — nothing was written. Re-run with --apply." : 'Done.'
