require "deliver/upload_metadata"

# Fastlane 2.240.1 fetches review details unconditionally, raising "No data"
# when none exist, and deletes existing attachments when no file is supplied.
# Listing-only uploads must preserve the review material managed in ASC.
# Keep upstream behavior (including errors) for an explicitly supplied file.
module SenkoPreserveReviewAttachments
  def review_attachment_file(version)
    return unless options[:app_review_attachment_file]

    super
  end
end

Deliver::UploadMetadata.prepend(SenkoPreserveReviewAttachments)
