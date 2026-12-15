# Exercises the actual lane with Fastlane actions stubbed; never contacts Google.
require "tempfile"

module UI
  def self.user_error!(message)
    raise ArgumentError, message
  end
end

class LaneHarness
  attr_reader :uploads

  def initialize
    @lanes = {}
    @uploads = []
    instance_eval(File.read(File.expand_path("../../fastlane/Fastfile", __dir__)), "Fastfile")
  end

  def desc(_text); end
  def platform(_name, &block); instance_eval(&block); end
  def lane(name, &block); @lanes[name] = block; end
  def upload_to_play_store(**options); @uploads << options; end
  def run; instance_exec(&@lanes.fetch(:upload_build)); end
end

class PlayUploadTest
  def assert(value)
    raise "Assertion failed" unless value
  end

  def refute(value); assert(!value); end
  def assert_equal(expected, actual); assert(expected == actual); end
  def assert_empty(value); assert(value.empty?); end
  def assert_raises(error)
    begin
      yield
    rescue error
      return
    end
    raise "Expected #{error}"
  end

  KEYS = %w[SENKO_RELEASE_BUILD BITRISE_GIT_TAG BITRISE_IO BITRISE_GIT_BRANCH BITRISE_PULL_REQUEST SUPPLY_JSON_KEY_DATA SUPPLY_JSON_KEY BITRISE_SIGNED_AAB_PATH].freeze

  def setup
    @saved = KEYS.to_h { |key| [key, ENV[key]] }
    KEYS.each { |key| ENV.delete(key) }
    ENV.update("BITRISE_IO" => "true", "BITRISE_GIT_BRANCH" => "main", "SUPPLY_JSON_KEY_DATA" => "test-only-placeholder")
    @bundle = Tempfile.new(["senko-test", ".aab"])
    @bundle.write("test-only-bundle")
    @bundle.flush
    ENV["BITRISE_SIGNED_AAB_PATH"] = @bundle.path
    @harness = LaneHarness.new
  end

  def teardown
    @saved.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    @bundle.close!
  end

  def test_upload_targets_internal_draft_and_skips_listing
    @harness.run
    options = @harness.uploads.fetch(0)
    assert_equal "internal", options[:track]
    assert_equal "draft", options[:release_status]
    assert_equal "com.usesenko.app", options[:package_name]
    assert_equal @bundle.path, options[:aab]
    assert options[:skip_upload_metadata]
    assert options[:changes_not_sent_for_review]
    assert options[:rescue_changes_not_sent_for_review]
    refute options[:skip_upload_aab]
  end

  def test_rejects_pull_request
    ENV["BITRISE_PULL_REQUEST"] = "42"
    assert_raises(ArgumentError) { @harness.run }
    assert_empty @harness.uploads
  end

  def test_rejects_tag_in_development_workflow
    ENV["BITRISE_GIT_TAG"] = "v1.5"
    assert_raises(ArgumentError) { @harness.run }
    assert_empty @harness.uploads
  end

  def test_rejects_non_main_branch
    ENV["BITRISE_GIT_BRANCH"] = "feature/test"
    assert_raises(ArgumentError) { @harness.run }
    assert_empty @harness.uploads
  end

  def test_requires_credentials
    ENV.delete("SUPPLY_JSON_KEY_DATA")
    assert_raises(ArgumentError) { @harness.run }
    assert_empty @harness.uploads
  end

  def test_requires_nonempty_bundle
    @bundle.truncate(0)
    assert_raises(ArgumentError) { @harness.run }
    assert_empty @harness.uploads
  end
end

tests = PlayUploadTest.instance_methods.grep(/^test_/)
tests.each do |name|
  test = PlayUploadTest.new
  begin
    test.setup
    test.public_send(name)
  ensure
    test.teardown
  end
end
puts "#{tests.size} Play upload checks passed (no network calls)."
