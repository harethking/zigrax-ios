# App Store Connect listing settings through the official API (no website session needed).
#   ruby scripts/asc.rb setup    -> privacy policy URL, age rating, free price in every country,
#                                   export compliance on the build, release after approval, status report
#   ruby scripts/asc.rb submit   -> sends version VERSION for App Review
#   ruby scripts/asc.rb release  -> new version VERSION: what's new text, waits for the uploaded build,
#                                   attaches it, release after approval, then sends it for App Review
# Needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH in the environment.
require "openssl"
require "base64"
require "json"
require "net/http"
require "uri"

APP = "6835940613"
VERSION = "1.0.80"
OLD_VERSION = "1.0.79"   # still in review: "swap" pulls it back and turns it into VERSION
# App Store search keywords (max 100 characters, no spaces, no words already in the app name, no other apps' names)
KEYWORDS = "شطرنج,chess,stockfish,ستوكفيش,ألغاز,لغز,puzzles,افتتاحيات,openings,zigrax,بطولات,مباريات,كش,ملك"
WHATS_NEW = {
  "ar" => "• مرآة العقل: نظام واحد يجمع التحليل المعمق والمدرب، يحفظ بصمتك الشطرنجية ومستواك وإنجازاتك، ويطلعلك تدريبات من أخطائك الحقيقية، ومدرب ذكي يشرحلك مبارياتك
• كل مباراة تحللها توصل لمرآة العقل تلقائياً، وبعد كل مباراة ملاحظات: شنو دا يتحسن، شنو نزل، وأي أخطاء بعدها تتكرر
• تذكير بالمباريات اللي لعبتها وما حللتها، وتحليلها بضغطة وحدة
• نسخ PGN من مبارياتك ضد البوتات والأصدقاء، وتحليل مباريات الأصدقاء
• إنشاء كورس: سوّي كورسك الخاص بالمحرر وانشره، مع كورسين جديدين: أخذ التعادل وتقييم المباراة
• استيراد قطع شطرنج خاصة بك من ملف zip
• الفيديو: تأثير صورة تطلع قبل النقلة اللي تختارها، وقوالب جاهزة واحفظ تصميمك كقالب
• زر الرجوع يرجع خطوة خطوة، وإخفاء الشريط السفلي بالصفحات الداخلية
• رابط كروب التليكرام
• تحسينات وإصلاحات",
  "en" => "• Mind Mirror: one system joining the deep analysis and the coach. It keeps your chess fingerprint, level and achievements, builds drills from your real mistakes, and an AI coach explains your games
• Every game you analyse reaches Mind Mirror on its own, with notes after each game: what is getting better, what got worse and which mistakes keep coming back
• A reminder for games you played but did not analyse, analysed in one tap
• Copy the PGN of your games against bots and friends, and analyse friend games
• Create a course: build your own course in the editor and publish it, plus two new courses on saving draws and judging a position
• Import your own chess pieces from a zip file
• Video: a picture pops up before the move you choose, ready templates, and save your design as a template
• The back button goes back one step at a time, and the bottom bar hides on inner pages
• Telegram group link
• Improvements and fixes"
}
PRIVACY = "https://zigrax-legal.vercel.app/privacy-policy.html"
SUBTITLE = "تحليل وألغاز وافتتاحيات"

def b64(s) = Base64.urlsafe_encode64(s, padding: false)

def token
  require "spaceship"
  @tok ||= Spaceship::ConnectAPI::Token.create(key_id: ENV.fetch("ASC_KEY_ID"), issuer_id: ENV.fetch("ASC_ISSUER_ID"), filepath: ENV.fetch("ASC_KEY_PATH"))
  @tok.refresh! if @tok.expired?
  @tok.text
end

def api(method, path, body = nil)
  uri = URI(path.start_with?("http") ? path : "https://api.appstoreconnect.apple.com#{path}")
  req = Net::HTTP.const_get(method.capitalize).new(uri)
  req["Authorization"] = "Bearer #{token}"
  req["Content-Type"] = "application/json"
  req.body = body.to_json if body
  res = nil
  8.times do |n|
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true) { |h| h.request(req) }
    break unless res.code.to_i == 401 || res.code.to_i >= 500
    sleep 6 * (n + 1)   # Apple's sign-in service is recovering from an outage: retry with a fresh token
    @tok = nil
    req["Authorization"] = "Bearer #{token}"
  end
  data = res.body.to_s.empty? ? {} : JSON.parse(res.body)
  unless res.code.to_i < 300
    errs = (data["errors"] || []).map { |e| "#{e['code']}: #{e['detail']} #{e.dig('source', 'pointer')} #{e['meta'] ? e['meta'].to_json[0, 1500] : ''}" }
    return { "error" => res.code, "errors" => errs }
  end
  data
end

def ok(label, r)
  if r["error"] then puts "✗ #{label}: #{r['error']} #{r['errors'].join(' | ')}"; false
  else puts "✓ #{label}"; true end
end

def all(path)
  out = []
  url = path
  while url
    r = api("GET", url)
    raise "GET #{path}: #{r['errors']}" if r["error"]
    out.concat(r["data"])
    url = r.dig("links", "next")
  end
  out
end

def version
  all("/v1/apps/#{APP}/appStoreVersions?filter[platform]=IOS").find { |v| v.dig("attributes", "versionString") == VERSION }
end

case ARGV[0]
when "setup"
  # 1. privacy policy URL (+ subtitle) on every listing language of the editable app info
  infos = all("/v1/apps/#{APP}/appInfos")
  info = infos.find { |i| %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED].include?(i.dig("attributes", "appStoreState") || i.dig("attributes", "state")) } || infos.first
  puts "app info #{info['id']} #{info['attributes'].slice('appStoreState', 'state', 'appStoreAgeRating').to_json}"
  all("/v1/appInfos/#{info['id']}/appInfoLocalizations").each do |l|
    a = l["attributes"]
    attrs = { privacyPolicyUrl: PRIVACY }
    attrs[:subtitle] = SUBTITLE if a["locale"].start_with?("ar")
    ok("privacy URL #{a['locale']} (subtitle was #{a['subtitle'].inspect})",
       api("PATCH", "/v1/appInfoLocalizations/#{l['id']}", { data: { type: "appInfoLocalizations", id: l["id"], attributes: attrs } }))
  end

  # 2. age rating: no objectionable content; players can chat with each other and the app shows ads
  ar = api("GET", "/v1/appInfos/#{info['id']}/ageRatingDeclaration")
  if ar["error"]
    puts "✗ age rating read: #{ar['errors'].join(' | ')}"
  else
    cur = ar.dig("data", "attributes")
    puts "age rating fields: #{cur.keys.join(',')}"
    want = {}
    cur.each_key do |k|
      want[k] =
        case k
        when "messagingAndChat", "userGeneratedContent", "advertising" then true
        when "socialMedia", "socialMediaAgeRestricted" then false
        when "gracRatingClassificationNumber" then nil
        when "gambling", "lootBox", "unrestrictedWebAccess", "seventeenPlus", "ageAssurance",
             "parentalControls", "healthOrWellnessTopics" then false
        when "kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride", "developerAgeRatingInfoUrl" then nil
        else cur[k].is_a?(TrueClass) || cur[k].is_a?(FalseClass) ? false : "NONE"
        end
    end
    want.delete_if { |k, v| v.nil? }
    r = api("PATCH", "/v1/ageRatingDeclarations/#{ar.dig('data', 'id')}", { data: { type: "ageRatingDeclarations", id: ar.dig("data", "id"), attributes: want } })
    if !ok("age rating", r)
      # drop fields the API refuses and try again
      bad = r["errors"].join(" ").scan(%r{/data/attributes/(\w+)}).flatten
      bad.each { |b| want.delete(b) }
      ok("age rating (without #{bad.join(',')})", api("PATCH", "/v1/ageRatingDeclarations/#{ar.dig('data', 'id')}", { data: { type: "ageRatingDeclarations", id: ar.dig("data", "id"), attributes: want } })) unless bad.empty?
    end
  end

  # 3. price: free, base country USA
  free = (all("/v1/apps/#{APP}/appPricePoints?filter[territory]=USA&limit=200").find { |p| p.dig("attributes", "customerPrice").to_f == 0.0 } rescue (puts "✗ price points: #{$!.message[0,200]}"; nil))
  if free
    ok("price free", api("POST", "/v1/appPriceSchedules", {
      data: { type: "appPriceSchedules",
              relationships: { app: { data: { type: "apps", id: APP } },
                               baseTerritory: { data: { type: "territories", id: "USA" } },
                               manualPrices: { data: [{ type: "appPrices", id: "${p0}" }] } } },
      included: [{ type: "appPrices", id: "${p0}", attributes: { startDate: nil },
                   relationships: { appPricePoint: { data: { type: "appPricePoints", id: free["id"] } } } }] }))
  else
    puts "✗ no free price point found"
  end

  # 4. available in every country (and new ones later)
  terr = (all("/v1/territories?limit=200").map { |t| t["id"] } rescue (puts "✗ territories: #{$!.message[0,200]}"; []))
  r = terr.empty? ? { "error" => "skip", "errors" => [] } : api("POST", "/v2/appAvailabilities", {
    data: { type: "appAvailabilities", attributes: { availableInNewTerritories: true },
            relationships: { app: { data: { type: "apps", id: APP } },
                             territoryAvailabilities: { data: terr.each_with_index.map { |_, i| { type: "territoryAvailabilities", id: "${t#{i}}" } } } } },
    included: terr.each_with_index.map { |t, i| { type: "territoryAvailabilities", id: "${t#{i}}", attributes: { available: true },
                                                  relationships: { territory: { data: { type: "territories", id: t } } } } } })
  ok("available in #{terr.size} countries", r) || puts("  (availability may already exist; check below)")

  # 5. version: release after approval, build export compliance
  v = version
  if v
    ok("release automatically after approval", api("PATCH", "/v1/appStoreVersions/#{v['id']}", { data: { type: "appStoreVersions", id: v["id"], attributes: { releaseType: "AFTER_APPROVAL" } } }))
    b = api("GET", "/v1/appStoreVersions/#{v['id']}/build")
    if (bd = b["data"])
      puts "build #{bd.dig('attributes', 'version')} state=#{bd.dig('attributes', 'processingState')} encryption=#{bd.dig('attributes', 'usesNonExemptEncryption').inspect}"
      if bd.dig("attributes", "usesNonExemptEncryption").nil?
        ok("export compliance (standard HTTPS only)", api("PATCH", "/v1/builds/#{bd['id']}", { data: { type: "builds", id: bd["id"], attributes: { usesNonExemptEncryption: false } } }))
      end
    else
      puts "✗ no build attached to #{VERSION}"
    end
  end

  # status report
  v = version
  puts "version #{VERSION}: #{v&.dig('attributes').to_h.slice('appStoreState', 'appVersionState', 'releaseType').to_json}"
  av = api("GET", "/v1/apps/#{APP}/appAvailabilityV2")
  puts "availability: #{av['error'] ? av['errors'].join(' | ') : av.dig('data', 'attributes').to_json}"
  ps = api("GET", "/v1/apps/#{APP}/appPriceSchedule")
  puts "price schedule: #{ps['error'] ? ps['errors'].join(' | ') : 'set'}"
  ar2 = api("GET", "/v1/appInfos/#{info['id']}/ageRatingDeclaration")
  puts "age rating now: #{ar2.dig('data', 'attributes').to_json}" unless ar2["error"]
when "certs"   # read only: which certificates and profiles exist (no names, this file is public)
  all("/v1/certificates?limit=200").each { |c| x = c["attributes"]; puts "cert #{c["id"]} #{x["certificateType"]} until #{x["expirationDate"]}" }
  all("/v1/profiles?limit=200&include=certificates").each { |p| x = p["attributes"]
    cs = (p.dig("relationships", "certificates", "data") || []).map { |c| c["id"] }.join(",")
    puts "profile #{x["profileType"]} #{x["profileState"]} made #{x["createdDate"]} #{x["name"].to_s.start_with?("ZIGRAX App Store CI") ? "(ours)" : "(other)"} certs #{cs}" }
  all("/v1/builds?filter[app]=#{APP}&limit=3&sort=-uploadedDate").each { |b| puts "build #{b.dig("attributes", "version")} #{b.dig("attributes", "processingState")} #{b.dig("attributes", "uploadedDate")}" } rescue puts("builds: #{$!.message[0, 80]}")
when "tf"   # read only: the newest build and who can test it (counts only, this file is public)
  40.times do
    b = api("GET", "/v1/builds?filter[app]=#{APP}&limit=1&sort=-uploadedDate&include=buildBetaDetail,preReleaseVersion")
    d = b["data"]&.first
    st = d&.dig("attributes", "processingState")
    v = (b["included"] || []).find { |x| x["type"] == "preReleaseVersions" }&.dig("attributes", "version")
    if v == "1.0.117" && st != "PROCESSING"
      puts "build #{v} (#{d.dig("attributes", "version")}) #{st} #{(b["included"] || []).find { |x| x["type"] == "buildBetaDetails" }&.dig("attributes", "internalBuildState")}"
      break
    end
    sleep 20
  end
  all("/v1/betaGroups?filter[app]=#{APP}").each { |g| x = g["attributes"]
    n = api("GET", "/v1/betaGroups/#{g["id"]}/betaTesters?limit=1").dig("meta", "paging", "total")
    puts "group internal=#{x["isInternalGroup"]} allBuilds=#{x["hasAccessToAllBuilds"]} testers=#{n}" }
  puts "1.0.80: #{version&.dig("attributes", "appStoreState")}"
when "status"
  all("/v1/apps/#{APP}/appStoreVersions?filter[versionString]=#{OLD_VERSION},#{VERSION}").each { |v| puts "#{v.dig('attributes', 'versionString')}: #{v.dig('attributes', 'appStoreState')}" }
when "release", "swap"
  # 0. swap: cancel the review of OLD_VERSION and rename that version to VERSION (Apple allows one version in progress)
  old = ARGV[0] == "swap" && !version && all("/v1/apps/#{APP}/appStoreVersions?filter[platform]=IOS").find { |x| x.dig("attributes", "versionString") == OLD_VERSION }
  puts "#{OLD_VERSION}: #{old.dig('attributes', 'appStoreState')}" if old
  old = nil if old && !%w[WAITING_FOR_REVIEW IN_REVIEW READY_FOR_REVIEW UNRESOLVED_ISSUES PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED REJECTED].include?(old.dig("attributes", "appStoreState"))   # already approved or live: just a new version
  if old
    all("/v1/reviewSubmissions?filter[app]=#{APP}&filter[platform]=IOS").each do |s|
      next unless %w[WAITING_FOR_REVIEW IN_REVIEW UNRESOLVED_ISSUES READY_FOR_REVIEW].include?(s.dig("attributes", "state"))
      ok("review of #{OLD_VERSION} cancelled (#{s.dig('attributes', 'state')})", api("PATCH", "/v1/reviewSubmissions/#{s['id']}", { data: { type: "reviewSubmissions", id: s["id"], attributes: { canceled: true } } }))
    end
    30.times do
      st = api("GET", "/v1/appStoreVersions/#{old['id']}").dig("data", "attributes", "appStoreState")
      puts "state #{st}"
      break if %w[DEVELOPER_REJECTED PREPARE_FOR_SUBMISSION REJECTED].include?(st)
      sleep 20
    end
    ok("#{OLD_VERSION} renamed to #{VERSION}", api("PATCH", "/v1/appStoreVersions/#{old['id']}", { data: { type: "appStoreVersions", id: old["id"], attributes: { versionString: VERSION } } })) or exit 1
  end
  # 1. the version (created if missing) and its "what's new" text
  v = version
  unless v
    r = api("POST", "/v1/appStoreVersions", { data: { type: "appStoreVersions", attributes: { platform: "IOS", versionString: VERSION, releaseType: "AFTER_APPROVAL" },
                                                      relationships: { app: { data: { type: "apps", id: APP } } } } })
    ok("version #{VERSION} created", r) or exit 1
    v = r["data"]
  end
  ok("release automatically after approval", api("PATCH", "/v1/appStoreVersions/#{v['id']}", { data: { type: "appStoreVersions", id: v["id"], attributes: { releaseType: "AFTER_APPROVAL" } } }))
  all("/v1/appStoreVersions/#{v['id']}/appStoreVersionLocalizations").each do |l|
    loc = l.dig("attributes", "locale")
    txt = loc.start_with?("ar") ? WHATS_NEW["ar"] : WHATS_NEW["en"]
    ok("what's new #{loc}", api("PATCH", "/v1/appStoreVersionLocalizations/#{l['id']}", { data: { type: "appStoreVersionLocalizations", id: l["id"], attributes: { whatsNew: txt, marketingUrl: "https://zigrax.com", keywords: KEYWORDS } } }))   # marketing URL = developer website: AdMob reads zigrax.com/app-ads.txt
  end
  # 2. wait for the uploaded build of this version to finish processing (up to ~35 min)
  bd = nil
  70.times do
    bs = all("/v1/builds?filter[app]=#{APP}&filter[preReleaseVersion.version]=#{VERSION}&sort=-uploadedDate&limit=5")
    bd = bs.first if bs.first && bs.first.dig("attributes", "processingState") == "VALID"   # the newest upload only
    puts "builds: #{bs.map { |b| "#{b.dig('attributes', 'version')}=#{b.dig('attributes', 'processingState')}" }.join(', ')}"
    break if bd || bs.any? { |b| %w[FAILED INVALID].include?(b.dig("attributes", "processingState")) }
    sleep 30
  end
  abort("no processed build for #{VERSION}") unless bd
  if bd.dig("attributes", "usesNonExemptEncryption").nil?
    ok("export compliance (standard HTTPS only)", api("PATCH", "/v1/builds/#{bd['id']}", { data: { type: "builds", id: bd["id"], attributes: { usesNonExemptEncryption: false } } }))
  end
  ok("build #{bd.dig('attributes', 'version')} attached", api("PATCH", "/v1/appStoreVersions/#{v['id']}/relationships/build", { data: { type: "builds", id: bd["id"] } })) or exit 1
  # 3. send it for review
  open = all("/v1/reviewSubmissions?filter[app]=#{APP}&filter[platform]=IOS").find { |s| %w[READY_FOR_REVIEW UNRESOLVED_ISSUES].include?(s.dig("attributes", "state")) }
  sub = open || api("POST", "/v1/reviewSubmissions", { data: { type: "reviewSubmissions", attributes: { platform: "IOS" }, relationships: { app: { data: { type: "apps", id: APP } } } } })["data"]
  abort("could not open a review submission") unless sub
  if all("/v1/reviewSubmissions/#{sub['id']}/items").empty?
    ok("version added", api("POST", "/v1/reviewSubmissionItems", { data: { type: "reviewSubmissionItems", relationships: {
      reviewSubmission: { data: { type: "reviewSubmissions", id: sub["id"] } }, appStoreVersion: { data: { type: "appStoreVersions", id: v["id"] } } } } })) or exit 1
  end
  ok("SENT FOR REVIEW", api("PATCH", "/v1/reviewSubmissions/#{sub['id']}", { data: { type: "reviewSubmissions", id: sub["id"], attributes: { submitted: true } } })) or exit 1
  puts "version #{VERSION}: #{version&.dig('attributes').to_h.slice('appStoreState', 'appVersionState').to_json}"
when "submit"
  v = version or abort("no version #{VERSION}")
  # a cancelled review stays "CANCELING" for a while; the version can join a new one only after that
  60.times do
    c = all("/v1/reviewSubmissions?filter[app]=#{APP}&filter[platform]=IOS").count { |x| x.dig("attributes", "state") == "CANCELING" }
    break if c.zero?
    puts "waiting: a cancelled review is still CANCELING"
    sleep 30
  end
  open = all("/v1/reviewSubmissions?filter[app]=#{APP}&filter[platform]=IOS").find { |s| %w[READY_FOR_REVIEW UNRESOLVED_ISSUES].include?(s.dig("attributes", "state")) }
  sub = open || api("POST", "/v1/reviewSubmissions", { data: { type: "reviewSubmissions", attributes: { platform: "IOS" }, relationships: { app: { data: { type: "apps", id: APP } } } } })["data"]
  abort("could not open a review submission") unless sub
  all("/v1/reviewSubmissions?filter[app]=#{APP}&filter[platform]=IOS").first(6).each { |x| puts "  submission #{x['id']} #{x.dig('attributes', 'state')}" }
  puts "submission #{sub['id']} #{sub.dig('attributes', 'state')}"
  items = all("/v1/reviewSubmissions/#{sub['id']}/items")
  if items.empty?
    ok("version added", api("POST", "/v1/reviewSubmissionItems", { data: { type: "reviewSubmissionItems", relationships: {
      reviewSubmission: { data: { type: "reviewSubmissions", id: sub["id"] } }, appStoreVersion: { data: { type: "appStoreVersions", id: v["id"] } } } } })) or exit 1
  end
  ok("SENT FOR REVIEW", api("PATCH", "/v1/reviewSubmissions/#{sub['id']}", { data: { type: "reviewSubmissions", id: sub["id"], attributes: { submitted: true } } })) or exit 1
  puts "version #{VERSION}: #{version&.dig('attributes').to_h.slice('appStoreState', 'appVersionState').to_json}"
else
  abort "usage: asc.rb setup|submit|release|swap|status"
end
