Rails.application.routes.draw do
  get "/users/:id/secret" => "secrets#show"
end
