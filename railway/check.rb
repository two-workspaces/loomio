# frozen_string_literal: true

# Checks the entrypoint runs before Loomio. The first output line is the notice's title, the
# rest its text. Exit 0 fine, 1 not yet (keep trying), 2 needs a fix.
#   check.rb vars    the template's variables
#   check.rb db      Postgres answers; prints "users=N"
#   check.rb redis   Redis answers
#   check.rb vapid   prints a new key pair for browser push notifications
require "openssl"
require "socket"
require "uri"

def stop(title, body, code = 2)
  puts title, body
  exit code
end

def parsed(name, schemes)
  value = ENV[name].to_s
  uri = begin
    URI.parse(value)
  rescue URI::InvalidURIError
    nil
  end
  return uri if uri && schemes.include?(uri.scheme) && !uri.host.to_s.empty?

  stop "#{name} is not a connection URL",
       "#{name} must look like #{schemes.first}://user:password@host:port/name.\n" \
       "In the template it points at the bundled service with a ${{…}} reference; put that back."
end

case ARGV[0]
when "vars"
  host = ENV["CANONICAL_HOST"].to_s
  if host.empty?
    stop "CANONICAL_HOST is empty",
         "Set CANONICAL_HOST to the address people open, without https://, or back to ${{RAILWAY_PUBLIC_DOMAIN}}.\n" \
         "If it already says that, give this service a public domain under Settings > Networking."
  end
  unless host.match?(/\A[a-z0-9]([a-z0-9.-]*[a-z0-9])?\z/i) && host.include?(".")
    stop "CANONICAL_HOST is not a host name",
         "CANONICAL_HOST must be only the host name, e.g. loomio.example.com: no https://, port or path."
  end
  key = ENV["SECRET_KEY_BASE"].to_s
  if key.length < 32
    stop "SECRET_KEY_BASE is missing or too short",
         "SECRET_KEY_BASE signs everyone's sessions and file links. It needs at least 32 random characters;\n" \
         "put the generated value back (a new one signs everyone out and breaks links to uploaded files)."
  end
  parsed("DATABASE_URL", %w[postgresql postgres])
  parsed("REDIS_URL", %w[redis rediss])
  api_key = ENV["SERVER_API_KEY"].to_s
  if !api_key.empty? && api_key.length < 17
    stop "SERVER_API_KEY is too short", "Loomio needs at least 17 characters. Remove the variable to keep the Server API off."
  end
  %w[WEB_CONCURRENCY MAX_THREADS FILE_UPLOAD_MAX_MB].each do |name|
    value = ENV[name].to_s
    next if value.empty? || value.match?(/\A\d{1,5}\z/) || (name == "WEB_CONCURRENCY" && value == "auto")

    stop "#{name} is not a number", "Set #{name} to a whole number, or remove it."
  end
  if ENV["SMTP_SERVER"] && !ENV["SMTP_PORT"].to_s.match?(/\A\d{1,5}\z/)
    stop "SMTP_PORT is missing", "SMTP_SERVER is set, so SMTP_PORT must be set too (usually 465 with SMTP_USE_SSL=1, or 587)."
  end

when "db"
  gem "pg"
  require "pg"
  uri = URI.parse(ENV.fetch("DATABASE_URL"))
  begin
    conn = PG.connect(ENV.fetch("DATABASE_URL").sub(/\?.*\z/, ""), connect_timeout: 5)
    has_users = conn.exec("SELECT to_regclass('public.users') IS NOT NULL AS found").getvalue(0, 0) == "t"
    puts "users=#{has_users ? conn.exec('SELECT count(*) FROM users').getvalue(0, 0) : 0}"
  rescue PG::Error => e
    text = e.message.to_s
    if text.include?("password authentication failed")
      stop "Postgres refused the password",
           "Postgres at #{uri.host} refused the user or password in DATABASE_URL.\n" \
           "Put the template's reference back: ${{Postgres.DATABASE_URL}}. Loomio starts by itself once it works.", 1
    elsif text.include?("does not exist")
      stop "the database in DATABASE_URL does not exist",
           "Postgres at #{uri.host} has no database or user with the name in DATABASE_URL.", 1
    else
      stop "Postgres is not answering",
           "Loomio can't reach Postgres at #{uri.host} (DATABASE_URL). Check that the Postgres service is running.\n" \
           "Loomio starts by itself once it answers.", 1
    end
  end

when "redis"
  uri = URI.parse(ENV.fetch("REDIS_URL"))
  begin
    sock = Socket.tcp(uri.host.delete("[]"), uri.port || 6379, connect_timeout: 5)
    if uri.scheme == "rediss"
      sock = OpenSSL::SSL::SSLSocket.new(sock)
      sock.connect
    end
    if uri.password
      pass = URI.decode_uri_component(uri.password)
      user = uri.user.to_s.empty? ? "default" : URI.decode_uri_component(uri.user)
      sock.write("*3\r\n$4\r\nAUTH\r\n$#{user.bytesize}\r\n#{user}\r\n$#{pass.bytesize}\r\n#{pass}\r\n")
      answer = sock.gets.to_s
      unless answer.start_with?("+OK")
        stop "Redis refused the password",
             "Redis at #{uri.host} refused the password in REDIS_URL.\n" \
             "Put the template's reference back: ${{Redis.REDIS_URL}}. Loomio starts by itself once it works.", 1
      end
    end
    sock.write("PING\r\n")
    raise IOError, "no PONG" unless sock.gets.to_s.start_with?("+PONG")
  rescue SystemCallError, SocketError, IOError, OpenSSL::SSL::SSLError
    stop "Redis is not answering",
         "Loomio can't reach Redis at #{uri.host} (REDIS_URL). Check that the Redis service is running.\n" \
         "Loomio starts by itself once it answers.", 1
  end

when "vapid"
  key = OpenSSL::PKey::EC.generate("prime256v1")
  encode = ->(bytes) { [bytes].pack("m0").tr("+/", "-_").delete("=") }
  puts "VAPID_PUBLIC_KEY=#{encode.call(key.public_key.to_bn.to_s(2))}"
  puts "VAPID_PRIVATE_KEY=#{encode.call(key.private_key.to_s(2).rjust(32, "\0"))}"

else
  abort "usage: check.rb vars|db|redis|vapid"
end
