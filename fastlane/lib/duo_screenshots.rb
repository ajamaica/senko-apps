require "digest"
require "json"
require "timeout"
require "spaceship"

# Fastlane 2.240.1 predates the Asset Library. Use its authenticated HTTP and
# multipart uploader with Apple's documented 4.5.1 library/placement API.
module SenkoDuoScreenshots
  CATEGORY = "APP_SCREENSHOTS_AND_PREVIEWS".freeze
  READY_STATES = %w[COMPLETE PREPARE_FOR_SUBMISSION READY_FOR_REVIEW WAITING_FOR_REVIEW IN_REVIEW ACCEPTED APPROVED].freeze
  ORIENTATIONS = { "portrait" => "2007x2853", "landscape" => "2853x2007" }.freeze

  # The store screenshot collection: six open scenes per locale from its
  # manifest, then the selected closed scenes for the same orientation.
  def self.plan(root:, orientation:, closed_scenes: [])
    size = ORIENTATIONS.fetch(orientation) { raise "orientation must be portrait or landscape" }
    exports = JSON.parse(File.read(File.join(root, "manifest.json"), encoding: "UTF-8")).fetch("exports")
    pick = lambda do |platform|
      exports.select { |row| row.fetch("platform") == platform }
             .group_by { |row| row.fetch("locale") }
             .transform_values { |rows| rows.sort_by { |row| row.fetch("scene") } }
    end
    open = pick.call("duo-open-#{orientation}")
    closed = pick.call("duo-closed-#{orientation}")
    raise "The collection has no Duo #{orientation} screenshots" if open.empty?
    expected = JSON.parse(File.read(File.join(__dir__, "..", "locales.json"), encoding: "UTF-8")).fetch("ios").values.flatten.uniq.sort
    unless open.keys.sort == expected
      raise "Duo #{orientation} locales differ from fastlane/locales.json: missing #{(expected - open.keys).sort}, extra #{(open.keys - expected).sort}"
    end
    open.to_h do |locale, rows|
      raise "Expected six Duo scenes for #{locale}" unless rows.size == 6
      extra = closed_scenes.map do |scene|
        rows.any? { |row| row.fetch("scene") == scene } or raise "Unknown closed Duo scene #{scene}"
        closed.fetch(locale, []).find { |row| row.fetch("scene") == scene } or raise "Missing closed Duo scenes for #{locale}"
      end
      paths = (rows + extra).map do |row|
        path = File.join(root, row.fetch("file"))
        raise "Missing #{row.fetch('file')}" unless File.file?(path)
        raise "#{row.fetch('file')} does not match its manifest checksum" unless
          Digest::SHA256.file(path).hexdigest == row.fetch("sha256")
        path
      end
      unless paths.first(6).all? { |path| dimensions(path) == size.split("x").map(&:to_i) }
        raise "Duo #{orientation} screenshots for #{locale} are not #{size}"
      end
      [locale, paths]
    end
  end

  def self.dimensions(path)
    File.binread(path, 24).byteslice(16, 8).unpack("N2")
  end

  def self.editable_version!(app:, version:)
    raise "Create Senko in App Store Connect before uploading." unless app
    editable = app.get_edit_app_store_version(platform: "IOS")
    unless editable && editable.version_string == version
      raise "Create or select editable App Store version #{version} before uploading Duo screenshots."
    end
    editable
  end

  def self.relation(type, id)
    { data: { type: type, id: id } }
  end

  class Library
    def initialize(client)
      @client = client
    end

    def get(path, params = nil)
      @client.get(path, params).body
    end

    def all(path, params = nil)
      records = []
      while path
        response = get(path, params)
        records.concat(response.fetch("data"))
        path = response.dig("links", "next")
        params = nil
      end
      records
    end

    def create(type, attributes, relationships)
      @client.post("v1/#{type}", { data: { type: type, attributes: attributes, relationships: relationships } }, tries: 1).body.fetch("data")
    end

    def delete_placement(id)
      @client.delete("v1/appAssetLibraryPlacements/#{id}")
    end

    def upload_image(library_id, path, reference)
      image = create("appAssetLibraryImages", {
        category: CATEGORY, fileName: File.basename(path), fileSize: File.size(path), referenceName: reference
      }, { assetLibrary: SenkoDuoScreenshots.relation("appAssetLibraries", library_id) })
      Spaceship::ConnectAPI::FileUploader.upload(image.fetch("attributes").fetch("uploadOperations"), File.binread(path))
      @client.patch("v1/appAssetLibraryImages/#{image.fetch('id')}", {
        data: { type: "appAssetLibraryImages", id: image.fetch("id"), attributes: { uploaded: true } }
      }).body.fetch("data")
    end

    def processed(image, timeout:)
      Timeout.timeout(timeout) do
        loop do
          attributes = image.fetch("attributes")
          state = attributes.fetch("state")
          # Apple can report a ready state before it fills in specId and
          # imageAsset; keep polling until both exist.
          return image if READY_STATES.include?(state) && attributes["specId"] && attributes["imageAsset"]
          unless (%w[AWAITING_UPLOAD UPLOAD_COMPLETE] + READY_STATES).include?(state)
            raise "Asset #{image['id']} is #{state}: #{image.dig('attributes', 'stateDetails')}"
          end
          sleep(2)
          image = get("v1/appAssetLibraryImages/#{image.fetch('id')}").fetch("data")
        end
      end
    end
  end

  # Discover the group, accepted image specification IDs, and screenshot limit
  # at runtime. No guessed device-set enum or fallback to a phone/iPad slot.
  def self.target(catalog, sizes, count)
    attributes = catalog.fetch("data").first.fetch("attributes")
    groups = attributes.fetch("placementProfileGroups").select do |group|
      group["displayClassId"] == "IPHONE_DUO" && group["platform"] == "IPHONE_APP_STORE"
    end
    raise "Apple's catalog must expose exactly one iPhone Duo placement group" unless groups.size == 1
    group = groups.first.fetch("placementProfileGroupId")
    type = attributes.fetch("placementTypes").find { |t| t["placementTypeId"] == "APP_SCREENSHOT" }
    raise "Apple's catalog does not accept screenshot assets" unless type && type.fetch("acceptsAssetCategories").include?(CATEGORY)
    mapping = type.fetch("specMappings").find { |m| m["placementGroupId"] == group }
    raise "Apple's catalog has no Duo screenshot mapping" unless mapping
    specs = sizes.to_h do |width, height|
      accepted = attributes.fetch("imageSpecs").select do |spec|
        dimensions = spec.fetch("dimensions")
        mapping.fetch("specs").include?(spec["specId"]) &&
          dimensions.values_at("minWidth", "maxWidth", "minHeight", "maxHeight") == [width, width, height, height] &&
          spec.fetch("mimeTypes").include?("image/png")
      end
      raise "Apple's catalog does not accept #{width}x#{height} Duo PNGs" if accepted.empty?
      [[width, height], accepted]
    end
    feature = attributes.fetch("features").find { |f| f["featureId"] == "APP_STORE_VERSIONS" }
    policy = feature && feature.fetch("placementPolicies").find { |p| p["placementType"] == "APP_SCREENSHOT" }
    limits = policy ? policy.fetch("groupLimits").select { |limit| limit.fetch("groupIds").include?(group) } : []
    maximum = limits.map { |limit| limit.fetch("maxCount") }.min
    raise "Apple's catalog does not allow #{count} Duo screenshots" unless maximum && maximum >= count
    { group: group, specs: specs, maximum: maximum }
  end

  def self.upload(app_id:, version:, plan:, api:, timeout: 600)
    paths = plan.values.flatten
    sizes = paths.map { |path| dimensions(path) }.uniq
    target = target(api.get("v1/appAssetLibraryRefData"), sizes, plan.values.map(&:size).max)
    localizations = version.get_app_store_version_localizations.to_h { |l| [l.locale, l] }
    missing = plan.keys - localizations.keys
    raise "Enable these App Store locales first: #{missing.join(', ')}" unless missing.empty?
    group = target.fetch(:group)
    placements = plan.keys.to_h do |locale|
      rows = api.all("v1/appStoreVersionLocalizations/#{localizations.fetch(locale).id}/placements", { sort: "placementGroupPosition", limit: 200 })
      [locale, rows.select { |row| row.dig("attributes", "placementGroup") == group }]
    end
    library_id = api.get("v1/apps/#{app_id}/assetLibrary").fetch("data").fetch("id")
    images = api.all("v1/appAssetLibraries/#{library_id}/images", { filter: { category: CATEGORY }, limit: 200 })
    # Upload everything first so Apple processes the batch in parallel, then
    # wait for each. Finish processing every new asset before removing any
    # existing placement.
    pending = paths.to_h do |path|
      reference = "senko-duo-#{Digest::SHA256.file(path).hexdigest}"
      image = images.find do |item|
        item.dig("attributes", "referenceName") == reference &&
          (READY_STATES + ["UPLOAD_COMPLETE"]).include?(item.dig("attributes", "state"))
      end
      unless image
        puts "Uploading Duo #{File.basename(File.dirname(path))}/#{File.basename(path)}"
        image = Timeout.timeout(timeout) { api.upload_image(library_id, path, reference) }
        images << image
      end
      [path, image]
    end
    ready = {}
    pending.each do |path, image|
      image = api.processed(image, timeout: timeout)
      attributes = image.fetch("attributes")
      size = dimensions(path)
      spec = target.fetch(:specs).fetch(size).find { |candidate| candidate["specId"] == attributes["specId"] }
      unless spec && attributes.fetch("imageAsset").values_at("width", "height") == size && File.size(path) <= spec.fetch("maxFileSize")
        raise "Apple processed #{path} with an unexpected specification; existing placements unchanged"
      end
      ready[path] = image.fetch("id")
    end

    plan.each do |locale, locale_paths|
      rows = placements.fetch(locale)
      obsolete = rows.select { |row| row.dig("attributes", "placementType") == "APP_SCREENSHOT" }
      selected = locale_paths.map do |path|
        match = obsolete.find { |row| row.dig("relationships", "image", "data", "id") == ready.fetch(path) }
        obsolete.delete(match) if match
        match
      end
      count = obsolete.size + selected.compact.size
      locale_paths.each_with_index do |path, index|
        next if selected[index]
        while count >= target.fetch(:maximum)
          old = obsolete.shift or raise "No replaceable Duo screenshot slots for #{locale}"
          api.delete_placement(old.fetch("id"))
          count -= 1
        end
        selected[index] = api.create("appAssetLibraryPlacements", { placementType: "APP_SCREENSHOT", placementGroup: group }, {
          image: relation("appAssetLibraryImages", ready.fetch(path)),
          appStoreVersionLocalization: relation("appStoreVersionLocalizations", localizations.fetch(locale).id)
        })
        count += 1
      end
      obsolete.each { |old| api.delete_placement(old.fetch("id")) }
      # Preserve any Duo previews and their relative slots in this group's order.
      remaining = selected.dup
      ordered = rows.filter_map do |row|
        row.dig("attributes", "placementType") == "APP_SCREENSHOT" ? remaining.shift : row
      end
      ordered.concat(remaining)
      api.create("appAssetLibraryPlacementOrderingRequests", { placementGroup: group }, {
        orderedPlacements: { data: ordered.map { |row| { type: "appAssetLibraryPlacements", id: row.fetch("id") } } },
        appStoreVersionLocalization: relation("appStoreVersionLocalizations", localizations.fetch(locale).id)
      })
    end
  end
end
