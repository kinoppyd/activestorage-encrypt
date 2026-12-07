class SecretsController < ActionController::Base
  def show
    # The host's authentication middleware supplies this Rack environment entry.
    current_user = request.env["dummy.current_user"]
    return head(:forbidden) unless current_user && current_user.id.to_s == params[:id]
    response.headers["Cache-Control"] = "private, no-store"
    send_data current_user.secret.download, filename: current_user.secret.filename.to_s,
      type: "application/octet-stream", disposition: "attachment"
  end
end
