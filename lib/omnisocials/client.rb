# frozen_string_literal: true

require "json"
require "net/http"
require "openssl"
require "securerandom"
require "time"
require "uri"

module OmniSocials
  # Synchronous client for the OmniSocials Public API.
  #
  #   require "omnisocials"
  #
  #   client = OmniSocials::Client.new  # reads OMNISOCIALS_API_KEY from env
  #   # or: OmniSocials::Client.new(api_key: "omsk_live_...", base_url: ...,
  #   #                             timeout: ..., max_retries: ...)
  #
  #   post = client.posts.create(
  #     content: "Hello from the SDK",
  #     channels: ["instagram", "linkedin"],
  #     scheduled_at: "2026-08-01T09:00:00Z"
  #   )
  #
  # Zero runtime dependencies: built on Net::HTTP, OpenSSL, and JSON from the
  # Ruby standard library. A fresh connection is opened per request, so there
  # is nothing to close.
  class Client
    DEFAULT_BASE_URL = "https://api.omnisocials.com/v1"
    DEFAULT_TIMEOUT = 30.0
    DEFAULT_MAX_RETRIES = 2
    USER_AGENT = "omnisocials-ruby/#{VERSION}"

    # Statuses that are retried automatically (alongside connection errors).
    RETRY_STATUSES = [429, 500, 502, 503, 504].freeze

    # How long a call waits, in total, for the answer of its first attempt.
    MAX_IN_PROGRESS_WAIT = 120.0

    METHOD_CLASSES = {
      "GET" => Net::HTTP::Get,
      "POST" => Net::HTTP::Post,
      "PATCH" => Net::HTTP::Patch,
      "PUT" => Net::HTTP::Put,
      "DELETE" => Net::HTTP::Delete
    }.freeze

    CONNECTION_ERRORS = [
      Errno::ECONNREFUSED,
      Errno::ECONNRESET,
      Errno::EHOSTUNREACH,
      Errno::ENETUNREACH,
      Errno::EPIPE,
      Errno::ETIMEDOUT,
      SocketError,
      EOFError,
      IOError,
      Net::OpenTimeout,
      Net::ReadTimeout,
      Net::WriteTimeout,
      OpenSSL::SSL::SSLError,
      Timeout::Error
    ].freeze

    attr_reader :api_key, :base_url, :timeout, :max_retries,
                :posts, :media, :folders, :hashtag_sets, :saved_texts, :calendar_notes, :approval_workflows,
                :accounts, :analytics, :credits, :audio, :locations, :instagram, :pinterest,
                :automations, :ads, :inbox, :webhooks, :tags,
                :limits, :feature_requests

    # api_key     - API key (omsk_live_*). Falls back to the
    #               OMNISOCIALS_API_KEY environment variable. Raises
    #               OmniSocials::AuthenticationError when neither is set.
    # base_url    - API base URL (default https://api.omnisocials.com/v1).
    # timeout     - per-request timeout in seconds (default 30).
    # max_retries - automatic retries after the first attempt (default 2),
    #               applied on 429, 5xx, and connection errors.
    def initialize(api_key: nil, base_url: nil, timeout: DEFAULT_TIMEOUT,
                   max_retries: DEFAULT_MAX_RETRIES)
      key = api_key.nil? || api_key.to_s.empty? ? ENV["OMNISOCIALS_API_KEY"] : api_key
      if key.nil? || key.to_s.empty?
        raise AuthenticationError.new(
          "No API key provided. Pass api_key: ... to OmniSocials::Client.new " \
          "or set the OMNISOCIALS_API_KEY environment variable. Create a key " \
          "in the OmniSocials app under Settings -> API Keys.",
          status: nil
        )
      end
      @api_key = key
      @base_url = (base_url || DEFAULT_BASE_URL).sub(%r{/+\z}, "")
      @timeout = Float(timeout)
      @max_retries = [max_retries.to_i, 0].max

      @posts = Resources::Posts.new(self)
      @media = Resources::Media.new(self)
      @folders = Resources::Folders.new(self)
      @hashtag_sets = Resources::HashtagSets.new(self)
      @saved_texts = Resources::SavedTexts.new(self)
      @calendar_notes = Resources::CalendarNotes.new(self)
      @tags = Resources::Tags.new(self)
      @approval_workflows = Resources::ApprovalWorkflows.new(self)
      @accounts = Resources::Accounts.new(self)
      @analytics = Resources::Analytics.new(self)
      @credits = Resources::Credits.new(self)
      @audio = Resources::Audio.new(self)
      @locations = Resources::Locations.new(self)
      @instagram = Resources::Instagram.new(self)
      @pinterest = Resources::Pinterest.new(self)
      @automations = Resources::Automations.new(self)
      @ads = Resources::Ads.new(self)
      @inbox = Resources::Inbox.new(self)
      @webhooks = Resources::Webhooks.new(self)
      @limits = Resources::Limits.new(self)
      @feature_requests = Resources::FeatureRequests.new(self)
    end

    # GET /health - API health check (no scopes required).
    def health
      request("GET", "/health")
    end

    # Perform an HTTP request against the API with automatic retries.
    #
    # Returns the parsed response body (Hash/Array) as-is, the raw text for
    # non-JSON responses, or nil for 204. Raises an OmniSocials::APIError
    # subclass on non-2xx and OmniSocials::APIConnectionError when no
    # response was ever received.
    #
    # retry_on: :rate_limit retries only a 429. A call that can start ad
    # spend uses it: after a 5xx, a timeout or a lost connection the first
    # attempt may have gone through, so it is never sent again.
    #
    # retry_on: :idempotent sends one Idempotency-Key on every attempt, so a
    # retry gets the answer of the first attempt and nothing is made twice.
    # The calls that create or publish a post use it. A 500 is not retried:
    # the post may be saved, and the API keeps no key for an error answer.
    def request(method, path, query: nil, json: nil, multipart: nil, retry_on: nil)
      uri = build_uri(path, query)
      key = SecureRandom.uuid if retry_on == :idempotent
      attempt = 0
      waited = 0.0

      loop do
        begin
          response = perform(method, uri, json: json, multipart: multipart, idempotency_key: key)
        rescue *CONNECTION_ERRORS => e
          # Not sent again when the call may have started ad spend.
          if retry_on == :rate_limit || attempt >= max_retries
            raise APIConnectionError,
                  "Connection error while requesting #{method} #{uri}: #{e.class}: #{e.message}"
          end

          sleep(Internal.backoff_delay(attempt, nil))
          attempt += 1
          next
        end

        should_retry, retry_after = retry_info(response, retry_on)
        if should_retry && attempt < max_retries
          sleep(Internal.backoff_delay(attempt, retry_after))
          attempt += 1
          next
        end

        if key && (wait = in_progress_wait(response, waited))
          sleep(wait)
          waited += wait
          next
        end
        return handle_response(response)
      end
    end

    private

    def build_uri(path, query)
      # Every id in path was encoded with Internal.path_segment; this refuses
      # an id of "", "." or ".." before the request is sent.
      uri = URI.parse("#{base_url}#{Internal.check_path(path)}")
      pairs = Internal.serialize_query(query)
      uri.query = URI.encode_www_form(pairs) if pairs
      uri
    end

    def perform(method, uri, json:, multipart:, idempotency_key: nil)
      request_class = METHOD_CLASSES.fetch(method) do
        raise ArgumentError, "Unsupported HTTP method: #{method}"
      end
      req = request_class.new(uri)
      req["Authorization"] = "Bearer #{api_key}"
      req["User-Agent"] = USER_AGENT
      req["Accept"] = "application/json"
      req["Idempotency-Key"] = idempotency_key if idempotency_key

      if json
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(json)
      elsif multipart
        boundary = "----OmniSocialsRuby#{SecureRandom.hex(16)}"
        req["Content-Type"] = "multipart/form-data; boundary=#{boundary}"
        req.body = Internal.multipart_body(
          boundary, multipart[:fields] || {}, multipart[:filename], multipart[:data]
        )
      end

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = timeout
      http.read_timeout = timeout
      http.write_timeout = timeout
      http.start { |conn| conn.request(req) }
    end

    def retry_info(response, retry_on)
      status = response.code.to_i
      server_error = RETRY_STATUSES.include?(status) || status >= 500
      server_error = false if retry_on == :rate_limit || (retry_on == :idempotent && status == 500)
      if status == 429 || server_error
        [true, parse_retry_after(response, Internal.parse_body(response.body))]
      else
        [false, nil]
      end
    end

    # Seconds to wait before asking for the answer of a first attempt that
    # still runs (409 "idempotency_in_progress"), or nil for any other answer
    # and once the wait is used up. Not a retry, so it does not count as one.
    def in_progress_wait(response, waited)
      return nil unless response.code.to_i == 409 && waited < MAX_IN_PROGRESS_WAIT

      body = Internal.parse_body(response.body)
      error = body["error"] if body.is_a?(Hash)
      return nil unless error.is_a?(Hash) && error["code"] == "idempotency_in_progress"

      wait = (parse_retry_after(response, body) || 5.0).clamp(1.0, 30.0)
      [wait, MAX_IN_PROGRESS_WAIT - waited].min
    end

    def handle_response(response)
      status = response.code.to_i
      return nil if status == 204
      return Internal.parse_body(response.body) if status >= 200 && status < 300

      raise error_from_response(response)
    end

    def error_from_response(response)
      body = Internal.parse_body(response.body)
      status = response.code.to_i

      code = nil
      message = "Request failed with status #{status}."
      if body.is_a?(Hash)
        error = body["error"]
        if error.is_a?(Hash)
          code = error["code"] if error["code"].is_a?(String)
          message = error["message"] if error["message"].is_a?(String)
        elsif body["message"].is_a?(String)
          message = body["message"]
        end
      end

      case status
      when 401
        AuthenticationError.new(message, status: status, code: code, body: body)
      when 403
        PermissionDeniedError.new(message, status: status, code: code, body: body)
      when 404
        NotFoundError.new(message, status: status, code: code, body: body)
      when 400, 422
        ValidationError.new(message, status: status, code: code, body: body)
      when 429
        RateLimitError.new(
          message,
          status: status, code: code, body: body,
          retry_after: parse_retry_after(response, body)
        )
      else
        if status >= 500
          ServerError.new(message, status: status, code: code, body: body)
        else
          APIError.new(message, status: status, code: code, body: body)
        end
      end
    end

    def parse_retry_after(response, body)
      header = response["retry-after"]
      if header
        stripped = header.strip
        return [stripped.to_f, 0.0].max if stripped.match?(/\A-?\d+(\.\d+)?\z/)

        begin
          return [Time.httpdate(stripped) - Time.now, 0.0].max
        rescue ArgumentError
          # Not an HTTP-date either; fall through to the body.
        end
      end
      if body.is_a?(Hash) && body["retry_after"].is_a?(Numeric)
        return [body["retry_after"].to_f, 0.0].max
      end

      nil
    end
  end
end
