# frozen_string_literal: true

module OmniSocials
  module Resources
    # Instagram resource: look up an account by its exact username.
    class Instagram
      def initialize(client)
        @client = client
      end

      # GET /instagram/lookup?username= - check one exact Instagram username
      # (with or without "@") before you tag it in user_tags.
      # data.found is true with the account (id, username, name,
      # profile_picture_url) for a public business or creator account. false
      # does not prove that the username is free: Instagram gives the same
      # answer for a personal, private or age-restricted account. A lookup
      # that could not run raises an APIError (409 for a missing connection,
      # 429 for a limit, 502 when Instagram did not answer). 100 lookups an
      # hour per workspace.
      def lookup(username)
        @client.request("GET", "/instagram/lookup", query: { "username" => username })
      end
    end
  end
end
