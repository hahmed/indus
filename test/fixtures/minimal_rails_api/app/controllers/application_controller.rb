class ApplicationController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods

  before_action :authenticate_by_bearer_token

  private
    def authenticate_by_bearer_token
      authenticate_or_request_with_http_token do |token, _options|
        AccessToken.find_by(token: token)&.allows?(request.method)
      end
    end
end
