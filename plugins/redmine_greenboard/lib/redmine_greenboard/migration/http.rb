# frozen_string_literal: true

require 'net/http'
require 'uri'
require 'json'
require 'ipaddr'
require 'resolv'

module RedmineGreenboard
  module Migration
    # Minimal JSON-over-HTTPS client for the source APIs. Credentials live only in the
    # headers of this object (built inside the job) and never reach the run's files or logs.
    class Http
      class Error < StandardError
        attr_reader :status

        def initialize(message, status = nil)
          super(message)
          @status = status
        end
      end

      MAX_RETRIES = 5
      MAX_DOWNLOAD = 100 * 1024 * 1024
      MAX_REDIRECTS = 5
      NETWORK_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNRESET, Errno::ECONNREFUSED,
                        Errno::EHOSTUNREACH, OpenSSL::SSL::SSLError, SocketError, EOFError].freeze

      Response = Struct.new(:status, :headers, :body) do
        def json = JSON.parse(body.to_s.empty? ? 'null' : body)
      end

      def initialize(base_url, headers: {}, query: {})
        @base = URI.parse(base_url.to_s.chomp('/'))
        raise Error, 'URL must start with https://' unless @base.is_a?(URI::HTTPS)

        @headers = headers
        @query = query
      end

      attr_reader :base

      def get_json(path, params = {})
        request(:get, path, params).json
      end

      def post_json(path, body)
        request(:post, path, {}, body).json
      end

      def get(path, params = {}) = request(:get, path, params)

      # Streams +url+ (absolute, or a path on the API host) to +dest+. Credentials are only
      # sent to the API host; redirects to other hosts (signed storage URLs) go without them.
      def download(url, dest, redirects = 0, attempt = 0)
        uri = absolute(url)
        check_target!(uri)
        Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 15, read_timeout: 120) do |h|
          req = Net::HTTP::Get.new(uri)
          headers_for(uri).each { |k, v| req[k] = v }
          h.request(req) do |res|
            case res
            when Net::HTTPRedirection
              raise Error, 'too many redirects' if redirects >= MAX_REDIRECTS

              return download(URI.join(uri, res['location']).to_s, dest, redirects + 1, attempt)
            when Net::HTTPSuccess
              size = 0
              File.open(dest, 'wb') do |f|
                res.read_body do |chunk|
                  size += chunk.bytesize
                  raise Error, 'attachment too large' if size > MAX_DOWNLOAD

                  f.write(chunk)
                end
              end
              return size
            else
              raise Error.new("download failed (#{res.code})", res.code.to_i)
            end
          end
        end
      rescue *NETWORK_ERRORS => e
        raise Error, "download failed (#{e.class})" if attempt >= 3

        sleep(2**attempt)
        download(url, dest, redirects, attempt + 1)
      end

      private

      def absolute(url)
        u = URI.parse(url.to_s)
        u.relative? ? URI.join("#{@base.scheme}://#{@base.host}:#{@base.port}", url.to_s) : u
      end

      # credentials only go back to the API origin itself (same scheme, host and port)
      def headers_for(uri)
        same = uri.scheme == @base.scheme && uri.host == @base.host && uri.port == @base.port
        same ? @headers : {}
      end

      # Files are fetched from URLs the API hands back (and their redirects): HTTPS only, and
      # never an address inside the server's own network — except the API host the admin typed
      # in (a self-hosted GitLab on the LAN serves its own uploads).
      def check_target!(uri)
        raise Error, 'only https:// downloads are allowed' unless uri.is_a?(URI::HTTPS)
        return if uri.host == @base.host

        addresses = Resolv.getaddresses(uri.host.to_s)
        raise Error, "cannot resolve #{uri.host}" if addresses.empty?

        addresses.each do |a|
          ip = IPAddr.new(a)
          raise Error, "refusing internal address for #{uri.host}" if ip.private? || ip.loopback? || ip.link_local?
        end
      end

      def request(method, path, params, body = nil, attempt = 0)
        uri = path.to_s.start_with?('http') ? URI.parse(path) : URI.parse("#{@base}#{path}")
        q = URI.decode_www_form(uri.query.to_s) + @query.to_a + flatten_params(params)
        uri.query = q.empty? ? nil : URI.encode_www_form(q)
        raise Error, 'only https:// is allowed' unless uri.is_a?(URI::HTTPS)

        res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 60) do |h|
          req = method == :post ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
          req['Accept'] = 'application/json'
          headers_for(uri).each { |k, v| req[k] = v }
          if body
            req['Content-Type'] = 'application/json'
            req.body = JSON.generate(body)
          end
          h.request(req)
        end
        code = res.code.to_i
      rescue *NETWORK_ERRORS => e
        raise Error, "connection failed (#{e.class})" if attempt >= MAX_RETRIES

        sleep(2**attempt)
        return request(method, path, params, body, attempt + 1)
      else
        if (code == 429 || code >= 500) && attempt < MAX_RETRIES
          sleep(retry_wait(res, attempt))
          return request(method, path, params, body, attempt + 1)
        end
        raise Error.new(error_message(code, res.body), code) unless code.between?(200, 299)

        Response.new(code, res.to_hash, res.body)
      end

      def flatten_params(params)
        params.flat_map do |k, v|
          Array(v).map { |x| [k.to_s, x.to_s] }
        end
      end

      def retry_wait(res, attempt)
        after = res['retry-after'].to_i
        return after.clamp(1, 60) if after.positive?

        reset = res['x-ratelimit-reset'].to_i
        return (reset - Time.now.to_i).clamp(1, 60) if reset > Time.now.to_i

        2**attempt
      end

      def error_message(code, body)
        hint =
          case code
          when 401 then 'authentication failed — check the key / token'
          when 403 then 'permission denied'
          when 404 then 'not found — check the URL and the project'
          else 'request failed'
          end
        detail = body.to_s.gsub(/\s+/, ' ')[0, 200]
        "#{hint} (HTTP #{code}) #{detail}"
      end
    end
  end
end
