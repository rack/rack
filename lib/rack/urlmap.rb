# frozen_string_literal: true

require 'set'

require_relative 'constants'
require_relative 'utils'

module Rack
  # Rack::URLMap takes a hash mapping urls or paths to apps, and
  # dispatches accordingly.  Support for HTTP/1.1 host names exists if
  # the URLs start with <tt>http://</tt> or <tt>https://</tt>.
  #
  # URLMap modifies the SCRIPT_NAME and PATH_INFO such that the part
  # relevant for dispatch is in the SCRIPT_NAME, and the rest in the
  # PATH_INFO.  This should be taken care of when you need to
  # reconstruct the URL in order to create links.
  #
  # URLMap dispatches in such a way that the longest paths are tried
  # first, since they are most specific.

  class URLMap
    PATH_SEP_CAPTURE = ::File::ALT_SEPARATOR ? /(\/|%2[fF]|\\|%5[cC])/n : /(\/|%2[fF])/n
    private_constant :PATH_SEP_CAPTURE

    def initialize(map = {})
      remap(map)
    end

    def remap(map)
      @known_hosts = Set[]
      @has_non_canonical_location = false
      @mapping = map.map { |location, app|
        if location =~ %r{\Ahttps?://(.*?)(/.*)}
          host, location = $1, $2
          @known_hosts << host
        else
          host = nil
        end

        unless location[0] == ?/
          raise ArgumentError, "paths need to start with /"
        end

        location = location.chomp('/')
        @has_non_canonical_location ||= needs_normalization?(location)
        location_segments = if location.empty?
          [].freeze
        else
          normalize_path_segments(location)[0].map { |seg| seg[2].freeze }.freeze
        end
        match = Regexp.new("\\A#{Regexp.quote(location).gsub('/', '/+')}(.*)", Regexp::NOENCODING).freeze

        [host, location, location_segments, match, app]
      }.sort_by do |(host, location, _, _, _)|
        [host ? -host.size : Float::INFINITY, -location.size]
      end
    end

    def call(env)
      path        = env[PATH_INFO]
      script_name = env[SCRIPT_NAME]
      http_host   = env[HTTP_HOST]
      server_name = env[SERVER_NAME]
      server_port = env[SERVER_PORT]

      raw_path = path.to_s
      if @has_non_canonical_location || needs_normalization?(raw_path)
        clean_segments, has_dot_segments, trailing_sep = normalize_path_segments(raw_path)
      end

      is_same_server = casecmp?(http_host, server_name) ||
                       casecmp?(http_host, "#{server_name}:#{server_port}")

      is_host_known = @known_hosts.include? http_host

      @mapping.each do |host, location, location_segments, match, app|
        unless casecmp?(http_host, host) \
            || casecmp?(server_name, host) \
            || (!host && is_same_server) \
            || (!host && !is_host_known) # If we don't have a matching host, default to the first without a specified host
          next
        end

        if clean_segments && !location_segments.empty?
          next unless segments_match?(clean_segments, location_segments)

          rest = if !has_dot_segments && (m = match.match(raw_path)) && (!m[1] || m[1].empty? || m[1][0] == ?/)
            m[1]
          else
            build_rest_path(clean_segments, location_segments.length, trailing_sep, raw_path.encoding)
          end
        else
          next unless m = match.match(raw_path)

          rest = m[1]
          next unless !rest || rest.empty? || rest[0] == ?/
        end

        env[SCRIPT_NAME] = (script_name + location)
        env[PATH_INFO] = rest

        return app.call(env)
      end

      [404, { CONTENT_TYPE => "text/plain", "x-cascade" => "pass" }, ["Not Found: #{path}"]]

    ensure
      env[PATH_INFO]   = path
      env[SCRIPT_NAME] = script_name
    end

    private

    def needs_normalization?(path)
      path.include?('%') ||
        path.include?('/.') ||
        path.include?('//') ||
        (::File::ALT_SEPARATOR && path.include?(::File::ALT_SEPARATOR))
    end

    def normalize_path_segments(raw_path)
      tokens = raw_path.b.split(PATH_SEP_CAPTURE, -1)
      return [nil, false, false] unless tokens[0].empty?

      clean = []
      has_dot_segments = false

      (1...tokens.length).step(2) do |i|
        sep = tokens[i]
        raw_seg = tokens[i + 1]
        next if raw_seg.empty?

        decoded = Utils.unescape_path(raw_seg)
        case decoded
        when '.'
          has_dot_segments = true
        when '..'
          has_dot_segments = true
          clean.pop
        else
          clean << [sep, raw_seg, decoded]
        end
      end

      trailing_sep = tokens.length > 1 && tokens[-1].empty?
      [clean, has_dot_segments, trailing_sep]
    end

    def segments_match?(clean_segments, location_segments)
      return false if clean_segments.length < location_segments.length

      location_segments.each_with_index do |loc_seg, idx|
        return false unless clean_segments[idx][2] == loc_seg
      end

      true
    end

    def build_rest_path(clean_segments, offset, trailing_sep, encoding)
      if offset >= clean_segments.length
        rest = trailing_sep ? '/'.b : ''.b
      else
        rest = String.new(capacity: 32).b
        rest << '/' << clean_segments[offset][1]
        ((offset + 1)...clean_segments.length).each do |i|
          seg = clean_segments[i]
          rest << seg[0] << seg[1]
        end
        rest << '/' if trailing_sep
      end
      rest.force_encoding(encoding)
    end

    def casecmp?(v1, v2)
      # if both nil, or they're the same string
      return true if v1 == v2

      # if either are nil... (but they're not the same)
      return false if v1.nil?
      return false if v2.nil?

      # otherwise check they're not case-insensitive the same
      v1.casecmp(v2).zero?
    end
  end
end
