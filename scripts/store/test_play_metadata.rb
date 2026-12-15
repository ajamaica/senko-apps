# Exercise Fastlane's actual metadata worker with a local fake Play client.
# No credentials, network, or Play releases are used.
require "tmpdir"
require "fileutils"
require_relative "../../fastlane/lib/play_listing_metadata"

class UnexpectedTrackLookup < StandardError; end
Listing = Struct.new(:title, :short_description, :full_description, :video, :saves) do
  def save; self.saves += 1; end
end
class ListingClient
  attr_reader :listings
  def initialize; @listings = {}; end
  def listing_for_language(language)
    @listings[language] ||= Listing.new(nil, nil, nil, nil, 0)
  end
  def tracks(*)
    raise UnexpectedTrackLookup, "A listing-only upload must not query tracks"
  end
end

def check(condition, message)
  raise message unless condition
end

def expect_error(type)
  begin
    yield
  rescue type
    return
  end
  raise "Expected #{type}"
end

Dir.mktmpdir do |root|
  %w[en-US es-MX .hidden].each do |locale|
    FileUtils.mkdir_p(File.join(root, locale))
    File.write(File.join(root, locale, "title.txt"), "Senko #{locale}")
  end
  Supply.config = {
    metadata_path: root, skip_upload_metadata: false,
    skip_upload_changelogs: true, skip_upload_images: true,
    skip_upload_screenshots: true, version_code: nil
  }
  uploader = Supply::Uploader.new
  client = ListingClient.new
  uploader.instance_variable_set(:@client, client)

  # Reproduce metadata-only upload with no version code or existing release.
  uploader.perform_upload_meta([], "production")
  check(client.listings.keys.sort == %w[en-US es-MX], "Upload every locale, ignoring hidden folders")
  check(client.listings["es-MX"].title == "Senko es-MX", "Real Fastlane worker must load and save localized text")

  # Multiple binaries must not duplicate app-level metadata work per version.
  uploader.perform_upload_meta([100, 101], "internal")
  check(client.listings.values.all? { |listing| listing.saves == 2 }, "Save each listing once per run")

  Supply.config[:skip_upload_metadata] = true
  uploader.perform_upload_meta([], "production")
  check(client.listings.values.all? { |listing| listing.saves == 2 }, "All-skipped upload must be a no-op")

  # Actual changelog requests must continue through the upstream release path.
  Supply.config[:skip_upload_changelogs] = false
  expect_error(UnexpectedTrackLookup) { uploader.perform_upload_meta([], "internal") }

  Supply.config[:skip_upload_changelogs] = true
  Supply.config[:skip_upload_metadata] = false
  Supply.config[:metadata_path] = File.join(root, "missing")
  expect_error(FastlaneCore::Interface::FastlaneError) { uploader.perform_upload_meta([], "internal") }
end
puts "5 Play metadata regression cases passed"
