require_relative "test_helper"

class AccessTest < StorageTest
  def setup
    ActiveStorage::Encrypt.configure(primary: "test", keys: { test: Base64.strict_encode64("k" * 32) })
    @user = User.create!
    @blob = attach(@user.secret, "confidential")
    @client = ActionDispatch::Integration::Session.new(Rails.application)
    @routes = Rails.application.routes.url_helpers
  end

  def test_all_standard_delivery_paths_refuse_encrypted_files
    variation = ActiveStorage::Variation.new(resize_to_limit: [1, 1]).key
    [@routes.rails_service_blob_path(@blob.signed_id, @blob.filename),
     @routes.rails_service_blob_proxy_path(@blob.signed_id, @blob.filename),
     @routes.rails_blob_representation_path(@blob.signed_id, variation, @blob.filename),
     @routes.rails_blob_representation_proxy_path(@blob.signed_id, variation, @blob.filename)].each do |path|
      @client.get(path)
      assert_equal 404, @client.response.status
      assert_nil @client.response.headers["Location"]
      refute_includes @client.response.body, "confidential"
      assert_includes @client.response.headers["Cache-Control"], "no-store"
    end
  end

  def test_application_authorizes_before_reading
    path = "/users/#{@user.id}/secret"
    reads = []
    listener = ->(*args) { reads << args.first }
    ActiveSupport::Notifications.subscribed(listener, /service_.*download.active_storage/) do
      @client.get(path, env: { "dummy.current_user" => User.create! })
      assert_equal 403, @client.response.status
      assert_empty reads
      @client.get(path, env: { "dummy.current_user" => @user })
      assert_equal 200, @client.response.status
      assert_equal "confidential", @client.response.body
      assert_includes @client.response.headers["Cache-Control"], "no-store"
    end
  end

  def test_direct_urls_range_and_derivatives
    [:url, :service_url_for_direct_upload, :service_headers_for_direct_upload].each do |method|
      assert_raises(ActiveStorage::Encrypt::Unsupported) { @blob.public_send(method) }
    end
    assert_raises(ActiveStorage::Encrypt::Unsupported) { @blob.download_chunk(0..1) }
    assert_raises(ActiveStorage::Encrypt::Unsupported) { ActiveStorage::Blob.compose([@blob], filename: "parts") }
    plain = attach(@user.avatar, "ordinary")
    assert_raises(ActiveStorage::Encrypt::Unsupported) { @blob.compose([plain.key]) }
    assert_equal "confidential", @blob.download
    assert_raises(ActiveStorage::InvariableError) { @blob.variant(resize_to_limit: [1, 1]) }
    assert_raises(ActiveStorage::UnpreviewableError) { @blob.preview(resize_to_limit: [1, 1]) }
    @blob.preprocessed(resize_to_limit: [1, 1])
    refute enqueued_jobs.any? { |job| job[:job] == ActiveStorage::TransformJob }
  end

  def test_normal_direct_upload_and_form_helper
    contents = "ordinary"
    @client.post(@routes.rails_direct_uploads_path, params: { blob: { filename: "public.txt",
      content_type: "text/plain", byte_size: contents.bytesize, checksum: OpenSSL::Digest::MD5.base64digest(contents) } }, as: :json)
    assert_equal 200, @client.response.status
    result = @client.response.parsed_body
    direct = result.fetch("direct_upload")
    if ENV["S3_TEST_ENDPOINT"]
      require "net/http"
      url = URI(direct.fetch("url"))
      response = Net::HTTP.start(url.host, url.port, use_ssl: url.scheme == "https") do |http|
        http.put(url.request_uri, contents, direct.fetch("headers"))
      end
      assert_equal "200", response.code
    else
      @client.put(URI(direct.fetch("url")).request_uri, params: contents, headers: direct.fetch("headers"))
      assert_equal 204, @client.response.status
    end
    @user.avatar.attach(result.fetch("signed_id"))
    assert_equal contents, @user.avatar.download
    assert_raises(ActiveStorage::Encrypt::Unsupported) { @user.secret.attach(result.fetch("signed_id")) }
    @client.get(@routes.rails_service_blob_path(@user.avatar.signed_id, "public.txt"))
    assert_equal 302, @client.response.status
    @client.get(@routes.rails_service_blob_proxy_path(@user.avatar.signed_id, "public.txt"), headers: { "Range" => "bytes=0-2" })
    assert_equal 206, @client.response.status
    assert_equal "ord", @client.response.body
    view = ActionView::Base.empty
    view.define_singleton_method(:rails_direct_uploads_url) { "/direct_uploads" }
    assert_includes view.file_field("user", "avatar", object: @user, direct_upload: true), "data-direct-upload-url"
    assert_raises(ActiveStorage::Encrypt::Unsupported) do
      view.file_field("user", "secret", object: @user, direct_upload: true)
    end
  end
end
