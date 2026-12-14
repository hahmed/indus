# frozen_string_literal: true

require_relative "example_app"

def build_env(method, path, query: "", body: nil, content_type: nil, accept: "application/json", auth: "", sec_fetch_site: "", request_id: "")
  env = {
    Rack::REQUEST_METHOD => method,
    Rack::SCRIPT_NAME => "",
    Rack::PATH_INFO => path,
    Rack::QUERY_STRING => query,
    Rack::SERVER_NAME => "example.org",
    Rack::SERVER_PORT => "80",
    Rack::SERVER_PROTOCOL => "HTTP/1.1",
    Rack::HTTP_HOST => "example.org",
    Rack::RACK_URL_SCHEME => "http",
    Rack::RACK_INPUT => RackRequestAcceptance::StringInput.new(body || ""),
    Rack::RACK_ERRORS => RackRequestAcceptance::ErrorBuffer.new,
    "HTTP_ACCEPT" => accept,
    "HTTP_AUTHORIZATION" => auth,
    "HTTP_SEC_FETCH_SITE" => sec_fetch_site,
    "HTTP_X_REQUEST_ID" => request_id,
  }
  env["CONTENT_TYPE"] = content_type if content_type
  env["CONTENT_LENGTH"] = body.bytesize.to_s if body
  env
end

def format_response(response)
  status = response[0]
  headers = response[1]
  body = response[2]

  puts "status=#{status}"
  if headers.is_a?(Hash)
    headers.keys.sort.each do |key|
      puts "header #{key}=#{headers[key]}"
    end
  else
    raise "unexpected Rack headers type"
  end

  if body.is_a?(RackRequestAcceptance::StreamingBody)
    begin
      body_text = body.to_a.join
      puts "body=#{body_text}"
    ensure
      body.close
      puts "body_closed=#{body.closed?}"
    end
  elsif body.is_a?(Array)
    chunks = []
    i = 0
    while i < body.length
      chunks << body[i]
      i += 1
    end
    puts "body_closed=n/a"
    puts "body=#{chunks.join}"
  else
    raise "unexpected Rack body type"
  end
end

def run_case(label, app, env)
  puts "=== #{label} ==="
  puts "has_entity_headers=#{env.key?("CONTENT_TYPE")}:#{env.key?("CONTENT_LENGTH")}"
  begin
    format_response(app.call(env))
  rescue => error
    puts "raised=#{error.class.name}:#{error.message}"
  end

  puts "env_after script=#{env[Rack::SCRIPT_NAME]} path=#{env[Rack::PATH_INFO]} logger=#{env[Rack::RACK_LOGGER].class.name}"
  puts "errors=#{env[Rack::RACK_ERRORS].string}"
end

app = RackRequestAcceptance::ExampleApp.build

puts "rack_version=#{Rack::VERSION}"

run_case(
  "unauth_post",
  app,
  build_env(
    Rack::POST,
    "/42/boards/1/columns.json",
    body: '{"column":{"name":"In Review"}}',
    content_type: "application/json",
    request_id: "req-001",
  )
)

run_case(
  "read_only_post",
  app,
  build_env(
    Rack::POST,
    "/42/boards/1/columns.json",
    body: '{"column":{"name":"In Review"}}',
    content_type: "application/json",
    auth: RackRequestAcceptance::ExampleApp::READ_TOKEN,
    request_id: "req-002",
  )
)

run_case(
  "cross_site_post",
  app,
  build_env(
    Rack::POST,
    "/42/boards/1/columns.json",
    body: '{"column":{"name":"In Review"}}',
    content_type: "application/json",
    auth: RackRequestAcceptance::ExampleApp::WRITE_TOKEN,
    sec_fetch_site: "cross-site",
    request_id: "req-003",
  )
)

run_case(
  "write_post",
  app,
  build_env(
    Rack::POST,
    "/42/boards/1/columns.json",
    body: '{"column":{"name":"In Review"}}',
    content_type: "application/json",
    auth: RackRequestAcceptance::ExampleApp::WRITE_TOKEN,
    request_id: "req-004",
  )
)

run_case(
  "read_get",
  app,
  build_env(
    Rack::GET,
    "/42/boards/1/columns.json",
    query: "limit=10",
    accept: "application/json",
    auth: RackRequestAcceptance::ExampleApp::READ_TOKEN,
    request_id: "req-005",
  )
)

run_case(
  "get_stream",
  app,
  build_env(Rack::GET, "/42/stream", accept: "text/plain", request_id: "req-006")
)

run_case(
  "get_stream_error",
  app,
  build_env(Rack::GET, "/42/stream-error", accept: "text/plain", request_id: "req-006b")
)

run_case(
  "get_missing",
  app,
  build_env(Rack::GET, "/42/missing", request_id: "req-007")
)

run_case(
  "post_bad_request",
  app,
  build_env(
    Rack::POST,
    "/42/boards/1/columns.json",
    body: "",
    content_type: "application/json",
    auth: RackRequestAcceptance::ExampleApp::WRITE_TOKEN,
    request_id: "req-008",
  )
)

run_case(
  "get_boom",
  app,
  build_env(Rack::GET, "/42/boom", request_id: "req-009")
)
