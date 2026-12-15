# Offline regression checks for the documented Asset Library request contract.
require "tmpdir"
require "fileutils"
require "json"
require "ostruct"
require_relative "../../fastlane/lib/duo_screenshots"

def check(condition, message)
  raise message unless condition
end

def fails_with(fragment)
  error = nil
  begin
    yield
  rescue RuntimeError => raised
    error = raised
  end
  check(error && error.message.include?(fragment), "Expected #{fragment.inspect}, got #{error.inspect}")
end

def catalog
  { "data" => [{ "attributes" => {
    "placementProfileGroups" => [{ "placementProfileGroupId" => "dynamic-duo-group", "platform" => "IPHONE_APP_STORE", "displayClassId" => "IPHONE_DUO" }],
    "placementTypes" => [{ "placementTypeId" => "APP_SCREENSHOT", "acceptsAssetCategories" => ["APP_SCREENSHOTS_AND_PREVIEWS"],
      "specMappings" => [{ "placementGroupId" => "dynamic-duo-group", "specs" => ["portrait-spec"] }] }],
    "imageSpecs" => [{ "specId" => "portrait-spec", "dimensions" => { "minWidth" => 2007, "maxWidth" => 2007, "minHeight" => 2853, "maxHeight" => 2853 }, "mimeTypes" => ["image/png"], "maxFileSize" => 10_000_000 }],
    "features" => [{ "featureId" => "APP_STORE_VERSIONS", "placementPolicies" => [{ "placementType" => "APP_SCREENSHOT", "groupLimits" => [{ "groupIds" => ["dynamic-duo-group"], "maxCount" => 10 }] }] }]
  } }] }
end

def placement(id, type: "APP_SCREENSHOT", group: "dynamic-duo-group", image: id)
  { "id" => id, "attributes" => { "placementType" => type, "placementGroup" => group },
    "relationships" => { "image" => { "data" => { "id" => image } } } }
end

class FakeLibrary
  attr_accessor :catalog, :fail_upload, :bad_spec
  attr_reader :placements, :images, :deleted, :uploads, :orders
  def initialize
    @catalog = Object.new.send(:catalog)
    @placements = (1..6).map { |i| Object.new.send(:placement, "old-#{i}") }
    @placements.insert(1, Object.new.send(:placement, "preview", type: "APP_PREVIEW"))
    @placements << Object.new.send(:placement, "regular", group: "regular-phone-group")
    @images, @deleted, @uploads, @orders = [], [], [], []
  end
  def get(path)
    return catalog if path == "v1/appAssetLibraryRefData"
    return { "data" => { "id" => "library" } } if path == "v1/apps/app/assetLibrary"
    raise "Unexpected GET #{path}"
  end
  def all(path, params)
    return placements.dup if path == "v1/appStoreVersionLocalizations/en/placements"
    return images.dup if path == "v1/appAssetLibraries/library/images"
    raise "Unexpected collection #{path}"
  end
  def upload_image(library_id, path, reference)
    raise "upload failed" if fail_upload
    @uploads << path
    image = { "id" => "image-#{uploads.size}", "attributes" => {
      "referenceName" => reference, "state" => "PREPARE_FOR_SUBMISSION", "specId" => bad_spec ? "wrong-spec" : "portrait-spec",
      "imageAsset" => { "width" => 2007, "height" => 2853 }
    } }
    images << image
    image
  end
  def processed(image, timeout:); image; end
  def delete_placement(id)
    deleted << id
    placements.reject! { |row| row["id"] == id }
  end
  def create(type, attributes, relationships)
    if type == "appAssetLibraryPlacements"
      check(uploads.size == 6, "Every image must process before placement changes")
      count = placements.count { |p| p.dig("attributes", "placementGroup") == "dynamic-duo-group" && p.dig("attributes", "placementType") == "APP_SCREENSHOT" }
      check(count < 10, "Respect catalog limit")
      check(attributes == { placementType: "APP_SCREENSHOT", placementGroup: "dynamic-duo-group" }, "Only place Duo screenshots")
      check(relationships[:appStoreVersionLocalization] == { data: { type: "appStoreVersionLocalizations", id: "en" } }, "Use version-localization relationship")
      id = relationships.fetch(:image).fetch(:data).fetch(:id)
      row = Object.new.send(:placement, "placed-#{id}", image: id)
      placements << row
      row
    elsif type == "appAssetLibraryPlacementOrderingRequests"
      check(attributes == { placementGroup: "dynamic-duo-group" }, "Scope ordering to Duo")
      ids = relationships.fetch(:orderedPlacements).fetch(:data).map { |row| row.fetch(:id) }
      orders << ids
      other = placements.reject { |p| ids.include?(p["id"]) }
      @placements = ids.map { |id| placements.find { |p| p["id"] == id } } + other
      { "id" => "order" }
    else
      raise "Unexpected write #{type}"
    end
  end
end

Dir.mktmpdir do |root|
  paths = (1..6).map do |i|
    path = File.join(root, "#{i}.png")
    File.binwrite(path, "\x89PNG\r\n\x1a\n".b + "\0".b * 8 + [2007, 2853].pack("N2") + "scene #{i}")
    path
  end
  plan = { "en-US" => paths }
  version = Object.new
  version.define_singleton_method(:get_app_store_version_localizations) { [OpenStruct.new(locale: "en-US", id: "en")] }
  run = ->(api, selected = plan) { SenkoDuoScreenshots.upload(app_id: "app", version: version, plan: selected, api: api) }
  api = FakeLibrary.new
  run.call(api)
  check(api.deleted.sort == (1..6).map { |i| "old-#{i}" }.sort, "Only delete obsolete Duo placements")
  check(api.orders.last == %w[placed-image-1 preview placed-image-2 placed-image-3 placed-image-4 placed-image-5 placed-image-6], "Preserve preview slot and story order")
  check(api.placements.any? { |row| row["id"] == "regular" }, "Keep other device placements")
  run.call(api)
  check(api.uploads.size == 6 && api.deleted.size == 6, "Reruns reuse content-addressed assets and existing placements")

  missing = FakeLibrary.new
  fails_with("Enable these App Store locales") { run.call(missing, plan.merge("ja" => paths)) }
  check(missing.uploads.empty? && missing.deleted.empty?, "Missing locale preflight must not mutate")
  unsupported = FakeLibrary.new
  unsupported.catalog["data"].first["attributes"]["placementProfileGroups"] = []
  fails_with("Duo placement group") { run.call(unsupported) }
  check(unsupported.uploads.empty? && unsupported.deleted.empty?, "Unsupported catalog must not mutate")
  wrong = FakeLibrary.new
  wrong.bad_spec = true
  fails_with("unexpected specification") { run.call(wrong) }
  check(wrong.deleted.empty? && wrong.orders.empty?, "Wrong processed specification must preserve existing placements")
  failed = FakeLibrary.new
  failed.fail_upload = true
  fails_with("upload failed") { run.call(failed) }
  check(failed.deleted.empty?, "Failed uploads must preserve existing placements")

  # Simulate interruption after some placements were created; all assets already exist.
  api.placements.delete_if { |row| row["id"] == "placed-image-3" }
  run.call(api)
  check(api.uploads.size == 6 && api.orders.last.include?("placed-image-3"), "Resume placements without uploading again")

  app = Object.new
  app.define_singleton_method(:get_edit_app_store_version) { |platform:| check(platform == "IOS", "iOS only"); OpenStruct.new(version_string: "1.5") }
  check(SenkoDuoScreenshots.editable_version!(app: app, version: "1.5").version_string == "1.5", "Accept matching editable version")
  fails_with("editable App Store version 1.6") { SenkoDuoScreenshots.editable_version!(app: app, version: "1.6") }
  fails_with("Create Senko") { SenkoDuoScreenshots.editable_version!(app: nil, version: "1.5") }
end

# Exercise the adapter with actual Spaceship response objects and pagination.
client = Object.new
calls = []
client.define_singleton_method(:get) do |path, params|
  calls << [path, params]
  body = path == "page-one" ? { "data" => [1], "links" => { "next" => "page-two" } } : { "data" => [2] }
  Spaceship::ConnectAPI::Response.new(body: body)
end
client.define_singleton_method(:post) do |path, body, tries:|
  check(path == "v1/appAssetLibraryPlacements" && tries == 1, "Do not blindly retry non-idempotent creates")
  check(body[:data] == { type: "appAssetLibraryPlacements", attributes: { placementType: "APP_SCREENSHOT" }, relationships: {} }, "JSON API create envelope")
  Spaceship::ConnectAPI::Response.new(body: { "data" => { "id" => "created" } })
end
adapter = SenkoDuoScreenshots::Library.new(client)
check(adapter.all("page-one", { limit: 200 }) == [1, 2] && calls.last == ["page-two", nil], "Follow every page without repeating filters")
check(adapter.create("appAssetLibraryPlacements", { placementType: "APP_SCREENSHOT" }, {})["id"] == "created", "Read created resource")
# Reservation and commit follow Apple's image API, which has no checksum field.
Dir.mktmpdir do |root|
  file = File.join(root, "scene.png")
  File.binwrite(file, "image-bytes")
  upload_client = Object.new
  upload_client.define_singleton_method(:post) do |path, body, tries:|
    data = body.fetch(:data)
    check(path == "v1/appAssetLibraryImages" && tries == 1, "Reserve library image once")
    check(data[:attributes] == { category: "APP_SCREENSHOTS_AND_PREVIEWS", fileName: "scene.png", fileSize: 11, referenceName: "reference" }, "Image reservation attributes")
    check(data[:relationships] == { assetLibrary: { data: { type: "appAssetLibraries", id: "library" } } }, "Image library relationship")
    Spaceship::ConnectAPI::Response.new(body: { "data" => { "id" => "asset", "attributes" => { "uploadOperations" => ["part"] } } })
  end
  upload_client.define_singleton_method(:patch) do |path, body|
    check(path == "v1/appAssetLibraryImages/asset", "Commit the reserved image")
    check(body == { data: { type: "appAssetLibraryImages", id: "asset", attributes: { uploaded: true } } }, "Commit uploaded alone; no legacy sourceFileChecksum")
    Spaceship::ConnectAPI::Response.new(body: { "data" => { "id" => "asset", "attributes" => { "state" => "PREPARE_FOR_SUBMISSION" } } })
  end
  processed_attributes = { "state" => "PREPARE_FOR_SUBMISSION", "specId" => "spec", "imageAsset" => { "width" => 2007, "height" => 2853 } }
  upload_client.define_singleton_method(:get) do |path, _params = nil|
    check(path == "v1/appAssetLibraryImages/asset", "Poll the image until Apple fills in its specification")
    Spaceship::ConnectAPI::Response.new(body: { "data" => { "id" => "asset", "attributes" => processed_attributes } })
  end
  uploader = Spaceship::ConnectAPI::FileUploader
  original = uploader.method(:upload)
  uploader.define_singleton_method(:upload) { |operations, bytes| check(operations == ["part"] && bytes == "image-bytes", "Transfer exact bytes using returned upload operations") }
  begin
    library = SenkoDuoScreenshots::Library.new(upload_client)
    image = library.upload_image("library", file, "reference")
    check(library.processed(image, timeout: 5).dig("attributes", "specId") == "spec", "Wait for specId after a ready state")
    fails_with("FAILED") { library.processed({ "id" => "failed", "attributes" => { "state" => "FAILED" } }, timeout: 1) }
  ensure
    uploader.define_singleton_method(:upload, original)
  end
end
repo = File.expand_path("../..", __dir__)
screens_root = ENV.fetch("SENKO_STORE_SCREENSHOTS", "").empty? ? File.join(repo, "docs/design/store-screenshots") : ENV["SENKO_STORE_SCREENSHOTS"]
if File.file?(File.join(screens_root, "manifest.json"))
  mixed = SenkoDuoScreenshots.plan(root: screens_root, orientation: "landscape",
                                   closed_scenes: %w[01-think-make 02-start-something])
  store_locales = JSON.parse(File.read(File.join(repo, "fastlane/locales.json"), encoding: "UTF-8")).fetch("ios").values.flatten.uniq
  check(mixed.size == store_locales.size && mixed.values.all? { |paths| paths.size == 8 }, "Six open plus the chosen closed scenes per locale")
  check(mixed["ja"].first.include?("/exports/duo-open-landscape/ja/01-think-make.png"), "Open scenes come first, in order")
  check(SenkoDuoScreenshots.dimensions(mixed["ja"].last) == [2034, 1398], "Closed scenes use the closed landscape size")
  fails_with("Unknown closed Duo scene") { SenkoDuoScreenshots.plan(root: screens_root, orientation: "portrait", closed_scenes: ["07-nope"]) }
  Dir.mktmpdir do |dir|
    manifest = JSON.parse(File.read(File.join(screens_root, "manifest.json"), encoding: "UTF-8"))
    row = manifest.fetch("exports").find { |r| r["platform"] == "duo-open-portrait" }
    manifest["exports"] = manifest.fetch("exports").map { |r| r.equal?(row) ? r.merge("sha256" => "0" * 64) : r }
    File.write(File.join(dir, "manifest.json"), JSON.generate(manifest))
    FileUtils.ln_s(File.join(screens_root, "exports"), File.join(dir, "exports"))
    fails_with("does not match its manifest checksum") { SenkoDuoScreenshots.plan(root: dir, orientation: "portrait") }
    manifest["exports"] = JSON.parse(File.read(File.join(screens_root, "manifest.json"), encoding: "UTF-8"))
                              .fetch("exports").reject { |r| r["locale"] == "ja" && r["platform"] == "duo-open-portrait" }
    File.write(File.join(dir, "manifest.json"), JSON.generate(manifest))
    fails_with("missing [\"ja\"]") { SenkoDuoScreenshots.plan(root: dir, orientation: "portrait") }
  end
else
  puts "Skipped the screenshot plan checks: no screenshot collection (set SENKO_STORE_SCREENSHOTS)."
end
puts "Duo Asset Library checks passed: catalog discovery, scoping, ordering, limits, retries, preflight, version guards, pagination, and the screenshot plan."
