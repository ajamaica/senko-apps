require "supply"

# Fastlane 2.240.1 requires a track/release in perform_upload_meta even when
# changelogs are skipped. Store listings belong to the app, not a release.
# Reuse its upload worker once per locale without reading or changing tracks.
module SenkoPlayListingMetadata
  def perform_upload_meta(version_codes, track_name)
    return super unless Supply.config[:skip_upload_changelogs]
    return unless metadata_path
    return if Supply.config[:skip_upload_metadata] &&
              Supply.config[:skip_upload_images] &&
              Supply.config[:skip_upload_screenshots]

    FastlaneCore::UI.user_error!("Could not find folder #{metadata_path}") unless File.directory?(metadata_path)

    worker = create_meta_upload_worker
    queue = Queue.new
    worker.batch_enqueue(all_languages.map { |language| Supply::Uploader::UploadJob.new(language, nil, queue) })
    worker.start
  end
end

Supply::Uploader.prepend(SenkoPlayListingMetadata)
