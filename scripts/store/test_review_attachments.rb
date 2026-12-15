# Exercise the pinned Fastlane implementation without contacting Apple.
require_relative "../../fastlane/lib/preserve_review_attachments"

Attachment = Struct.new(:deleted) do
  def delete!; self.deleted = true; end
end
Detail = Struct.new(:app_store_review_attachments, :uploaded_path) do
  def upload_attachment(path:); self.uploaded_path = path; end
end
Version = Struct.new(:detail, :error, :fetch_count) do
  def fetch_app_store_review_detail
    self.fetch_count += 1
    raise error if error
    detail
  end
end

def check(condition, message)
  raise message unless condition
end

# This reproduces the CI response. No attachment means no review-detail lookup.
version = Version.new(nil, RuntimeError.new("No data"), 0)
Deliver::UploadMetadata.new({}).review_attachment_file(version)
check(version.fetch_count.zero?, "Absent review details must not break listing uploads")

# Existing review attachments are retained, not silently removed.
attachment = Attachment.new(false)
detail = Detail.new([attachment], nil)
version = Version.new(detail, nil, 0)
Deliver::UploadMetadata.new(app_review_attachment_file: nil).review_attachment_file(version)
check(version.fetch_count.zero? && !attachment.deleted, "Existing review attachments must be preserved")

# Explicit attachment requests still use Fastlane's real replacement behavior.
Deliver::UploadMetadata.new(app_review_attachment_file: "review-demo.pdf").review_attachment_file(version)
check(version.fetch_count == 1, "Explicit upload must fetch review details")
check(attachment.deleted && detail.uploaded_path == "review-demo.pdf", "Explicit replacement must reach Fastlane")

# Authentication, permissions, and API errors must still fail explicit uploads.
version = Version.new(nil, RuntimeError.new("permission denied"), 0)
begin
  Deliver::UploadMetadata.new(app_review_attachment_file: "review-demo.pdf").review_attachment_file(version)
  raise "Expected explicit upload to fail"
rescue RuntimeError => error
  check(error.message == "permission denied", "Real upload errors must not be swallowed")
end
puts "4 review-attachment regression cases passed"
