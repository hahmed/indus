# frozen_string_literal: true

require "rack/version"
require "rack/constants"
require "rack/bad_request"
require "rack/null_logger"
require "rack/mime"

module RackRequestAcceptance
  class BadRequestError < StandardError
    include Rack::BadRequest
  end

  class StringInput
    def initialize(content)
      @content = content
      @pos = 0
    end

    def read
      rest = @content[@pos..-1]
      @pos = @content.bytesize
      rest || ""
    end

    def rewind
      @pos = 0
      0
    end
  end

  class ErrorBuffer
    def initialize
      @lines = []
    end

    def puts(message)
      @lines << message.to_s
      nil
    end

    def write(message)
      text = message.to_s
      @lines << text
      text.bytesize
    end

    def flush
      self
    end

    def string
      @lines.join("\n")
    end
  end

  class StreamingBody
    def initialize(chunks, fail_on_read: false)
      @chunks = chunks
      @fail_on_read = fail_on_read
      @closed = false
    end

    def each(&block)
      @chunks.each { |chunk| block.call(chunk) }
      raise RuntimeError, "stream iteration failed" if @fail_on_read
    end

    def to_a
      out = []
      each { |chunk| out << chunk }
      out
    end

    def close
      @closed = true
      nil
    end

    def closed?
      @closed
    end
  end

  class TenantPrefixMiddleware
    def initialize(app)
      @app = app
    end

    def call(env)
      original_script = env[Rack::SCRIPT_NAME].to_s
      original_path = env[Rack::PATH_INFO].to_s

      if original_path.start_with?("/")
        rest = original_path[1..-1]
        slash = rest.index("/")
        if slash
          prefix = "/" + rest[0, slash]
          remaining = rest[slash..-1]
          env[Rack::SCRIPT_NAME] = original_script + prefix
          env[Rack::PATH_INFO] = remaining
        end
      end

      @app.call(env)
    ensure
      env[Rack::SCRIPT_NAME] = original_script
      env[Rack::PATH_INFO] = original_path
    end
  end

  class ErrorCaptureMiddleware
    def initialize(app)
      @app = app
    end

    def call(env)
      @app.call(env)
    rescue BadRequestError => error
      env[Rack::RACK_ERRORS].puts("bad_request: #{error.message}")
      [
        400,
        {
          Rack::CONTENT_TYPE => Rack::Mime.mime_type(".txt"),
          "x-rack-version" => Rack.release,
        },
        ["bad request: #{error.message}"],
      ]
    end
  end

  class ExampleApp
    WRITE_TOKEN = "Bearer write-token"
    READ_TOKEN = "Bearer read-token"

    def self.build
      Rack::NullLogger.new(
        ErrorCaptureMiddleware.new(
          TenantPrefixMiddleware.new(new)
        )
      )
    end

    def initialize
      @columns = []
    end

    def call(env)
      logger = env[Rack::RACK_LOGGER]
      logger.info("request #{env[Rack::REQUEST_METHOD]} #{env[Rack::PATH_INFO]}") if logger

      method = env[Rack::REQUEST_METHOD]
      path = env[Rack::PATH_INFO]

      if method == Rack::POST && path == "/boards/1/columns.json"
        handle_create_column(env)
      elsif method == Rack::GET && path == "/boards/1/columns.json"
        handle_index_columns(env)
      elsif method == Rack::GET && path == "/stream"
        handle_stream(env)
      elsif method == Rack::GET && path == "/stream-error"
        handle_stream_error(env)
      elsif method == Rack::GET && path == "/boom"
        raise RuntimeError, "unhandled app failure"
      else
        handle_not_found(env)
      end
    end

    private
      def handle_create_column(env)
        auth = env["HTTP_AUTHORIZATION"].to_s
        if auth.empty?
          return redirect_to_login(env)
        end
        if auth != WRITE_TOKEN
          return [
            401,
            {
              Rack::CONTENT_TYPE => Rack::Mime.mime_type(".json"),
              "x-rack-version" => Rack.release,
            },
            ['{"error":"unauthorized"}'],
          ]
        end
        if env["HTTP_SEC_FETCH_SITE"].to_s == "cross-site"
          return [
            422,
            {
              Rack::CONTENT_TYPE => Rack::Mime.mime_type(".json"),
              "x-rack-version" => Rack.release,
            },
            ['{"error":"invalid_origin"}'],
          ]
        end

        raw_body = env[Rack::RACK_INPUT].read.to_s
        if raw_body.empty?
          raise BadRequestError, "empty request body"
        else
          id = @columns.size + 1
          @columns << raw_body
          response_body = "{\"id\":#{id},\"tenant\":\"#{env[Rack::SCRIPT_NAME]}\",\"payload\":#{raw_body}}"
          headers = {
            Rack::CONTENT_TYPE => Rack::Mime.mime_type(".json"),
            Rack::CONTENT_LENGTH => response_body.bytesize.to_s,
            "location" => "#{env[Rack::SCRIPT_NAME]}/boards/1/columns/#{id}.json",
            "x-rack-version" => Rack.release,
          }
          [201, headers, [response_body]]
        end
      end

      def handle_index_columns(env)
        auth = env["HTTP_AUTHORIZATION"].to_s
        if auth != READ_TOKEN && auth != WRITE_TOKEN
          return redirect_to_login(env)
        end

        accept = env["HTTP_ACCEPT"].to_s
        accept = "*/*" if accept.empty?
        content_type = Rack::Mime.match?("application/json", accept) ? Rack::Mime.mime_type(".json") : Rack::Mime.mime_type(".txt")
        response_body = "[#{@columns.join(",")}]"
        headers = {
          Rack::CONTENT_TYPE => content_type,
          Rack::CACHE_CONTROL => "no-store",
          "x-rack-version" => Rack.release,
          "x-request-id" => env["HTTP_X_REQUEST_ID"].to_s,
          "x-query" => env[Rack::QUERY_STRING].to_s,
        }
        [200, headers, [response_body]]
      end

      def handle_stream(env)
        headers = {
          Rack::CONTENT_TYPE => Rack::Mime.mime_type(".txt"),
          "x-rack-version" => Rack.release,
        }
        [200, headers, StreamingBody.new(["chunk-1:", "chunk-2:#{env[Rack::SCRIPT_NAME]}"])]
      end

      def handle_stream_error(env)
        headers = {
          Rack::CONTENT_TYPE => Rack::Mime.mime_type(".txt"),
          "x-rack-version" => Rack.release,
        }
        [200, headers, StreamingBody.new(["partial:"], fail_on_read: true)]
      end

      def handle_not_found(env)
        headers = {
          Rack::CONTENT_TYPE => Rack::Mime.mime_type(".txt"),
          "x-rack-version" => Rack.release,
        }
        [404, headers, ["not found: #{env[Rack::SCRIPT_NAME]}#{env[Rack::PATH_INFO]}"]]
      end

      def redirect_to_login(env)
        host = env[Rack::HTTP_HOST] || env[Rack::SERVER_NAME]
        scheme = env[Rack::RACK_URL_SCHEME] || "http"
        [
          302,
          {
            Rack::CONTENT_TYPE => Rack::Mime.mime_type(".txt"),
            "location" => "#{scheme}://#{host}/session/new",
            "x-rack-version" => Rack.release,
          },
          ["redirect"],
        ]
      end
  end
end
