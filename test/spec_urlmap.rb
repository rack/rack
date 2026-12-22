# frozen_string_literal: true

require_relative 'helper'

separate_testing do
  require_relative '../lib/rack/urlmap'
  require_relative '../lib/rack/lint'
  require_relative '../lib/rack/mock_request'
  require_relative '../lib/rack/files'
end

describe Rack::URLMap do
  it "dispatches paths correctly" do
    app = lambda { |env|
      [200, {
        'x-scriptname' => env['SCRIPT_NAME'],
        'x-pathinfo' => env['PATH_INFO'],
        'content-type' => 'text/plain'
      }, [""]]
    }
    map = Rack::Lint.new(Rack::URLMap.new({
      'http://foo.org/bar' => app,
      '/foo' => app,
      '/foo/bar' => app
    }))

    res = Rack::MockRequest.new(map).get("/")
    res.must_be :not_found?

    res = Rack::MockRequest.new(map).get("/qux")
    res.must_be :not_found?

    res = Rack::MockRequest.new(map).get("/foo")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/foo"
    res["x-pathinfo"].must_equal ""

    res = Rack::MockRequest.new(map).get("/foo/")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/foo"
    res["x-pathinfo"].must_equal "/"

    res = Rack::MockRequest.new(map).get("/foo/bar")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/foo/bar"
    res["x-pathinfo"].must_equal ""

    res = Rack::MockRequest.new(map).get("/foo/bard")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/foo"
    res["x-pathinfo"].must_equal "/bard"

    res = Rack::MockRequest.new(map).get("/foo/bar/")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/foo/bar"
    res["x-pathinfo"].must_equal "/"

    res = Rack::MockRequest.new(map).get("/foo///bar//quux")
    res.status.must_equal 200
    res.must_be :ok?
    res["x-scriptname"].must_equal "/foo/bar"
    res["x-pathinfo"].must_equal "//quux"

    res = Rack::MockRequest.new(map).get("/foo/quux", "SCRIPT_NAME" => "/bleh")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/bleh/foo"
    res["x-pathinfo"].must_equal "/quux"

    res = Rack::MockRequest.new(map).get("/bar", 'HTTP_HOST' => 'foo.org')
    res.must_be :ok?
    res["x-scriptname"].must_equal "/bar"
    res["x-pathinfo"].must_be :empty?

    res = Rack::MockRequest.new(map).get("/bar/", 'HTTP_HOST' => 'foo.org')
    res.must_be :ok?
    res["x-scriptname"].must_equal "/bar"
    res["x-pathinfo"].must_equal '/'
  end


  it "dispatches hosts correctly" do
    map = Rack::Lint.new(Rack::URLMap.new("http://foo.org/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "foo.org",
                                "x-host" => env["HTTP_HOST"] || env["SERVER_NAME"],
                              }, [""]]},
                           "http://subdomain.foo.org/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "subdomain.foo.org",
                                "x-host" => env["HTTP_HOST"] || env["SERVER_NAME"],
                              }, [""]]},
                           "http://bar.org/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "bar.org",
                                "x-host" => env["HTTP_HOST"] || env["SERVER_NAME"],
                              }, [""]]},
                           "/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "default.org",
                                "x-host" => env["HTTP_HOST"] || env["SERVER_NAME"],
                              }, [""]]}
                           ))

    res = Rack::MockRequest.new(map).get("/")
    res.must_be :ok?
    res["x-position"].must_equal "default.org"

    res = Rack::MockRequest.new(map).get("/", "HTTP_HOST" => "bar.org")
    res.must_be :ok?
    res["x-position"].must_equal "bar.org"

    res = Rack::MockRequest.new(map).get("/", "HTTP_HOST" => "foo.org")
    res.must_be :ok?
    res["x-position"].must_equal "foo.org"

    res = Rack::MockRequest.new(map).get("/", "HTTP_HOST" => "subdomain.foo.org", "SERVER_NAME" => "foo.org")
    res.must_be :ok?
    res["x-position"].must_equal "subdomain.foo.org"

    res = Rack::MockRequest.new(map).get("http://foo.org/")
    res.must_be :ok?
    res["x-position"].must_equal "foo.org"

    res = Rack::MockRequest.new(map).get("/", "HTTP_HOST" => "example.org")
    res.must_be :ok?
    res["x-position"].must_equal "default.org"

    res = Rack::MockRequest.new(map).get("/", "HTTP_HOST" => "any-host.org")
    res.must_be :ok?
    res["x-position"].must_equal "default.org"

    res = Rack::MockRequest.new(map).get("/", "HTTP_HOST" => "any-host.org", "HTTP_X_FORWARDED_HOST" => "any-host.org")
    res.must_be :ok?
    res["x-position"].must_equal "default.org"

    res = Rack::MockRequest.new(map).get("/",
                                         "HTTP_HOST" => "example.org:9292",
                                         "SERVER_PORT" => "9292")
    res.must_be :ok?
    res["x-position"].must_equal "default.org"
  end

  it "be nestable" do
    map = Rack::Lint.new(Rack::URLMap.new("/foo" =>
      Rack::URLMap.new("/bar" =>
        Rack::URLMap.new("/quux" => lambda { |env|
                           [200,
                            { "content-type" => "text/plain",
                              "x-position" => "/foo/bar/quux",
                              "x-pathinfo" => env["PATH_INFO"],
                              "x-scriptname" => env["SCRIPT_NAME"],
                            }, [""]]}
                         ))))

    res = Rack::MockRequest.new(map).get("/foo/bar")
    res.must_be :not_found?

    res = Rack::MockRequest.new(map).get("/foo/bar/quux")
    res.must_be :ok?
    res["x-position"].must_equal "/foo/bar/quux"
    res["x-pathinfo"].must_equal ""
    res["x-scriptname"].must_equal "/foo/bar/quux"
  end

  it "route root apps correctly" do
    map = Rack::Lint.new(Rack::URLMap.new("/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "root",
                                "x-pathinfo" => env["PATH_INFO"],
                                "x-scriptname" => env["SCRIPT_NAME"]
                              }, [""]]},
                           "/foo" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "foo",
                                "x-pathinfo" => env["PATH_INFO"],
                                "x-scriptname" => env["SCRIPT_NAME"]
                              }, [""]]}
                           ))

    res = Rack::MockRequest.new(map).get("/foo/bar")
    res.must_be :ok?
    res["x-position"].must_equal "foo"
    res["x-pathinfo"].must_equal "/bar"
    res["x-scriptname"].must_equal "/foo"

    res = Rack::MockRequest.new(map).get("/foo")
    res.must_be :ok?
    res["x-position"].must_equal "foo"
    res["x-pathinfo"].must_equal ""
    res["x-scriptname"].must_equal "/foo"

    res = Rack::MockRequest.new(map).get("/bar")
    res.must_be :ok?
    res["x-position"].must_equal "root"
    res["x-pathinfo"].must_equal "/bar"
    res["x-scriptname"].must_equal ""

    res = Rack::MockRequest.new(map).get("")
    res.must_be :ok?
    res["x-position"].must_equal "root"
    res["x-pathinfo"].must_equal "/"
    res["x-scriptname"].must_equal ""
  end

  it "not squeeze slashes" do
    map = Rack::Lint.new(Rack::URLMap.new("/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "root",
                                "x-pathinfo" => env["PATH_INFO"],
                                "x-scriptname" => env["SCRIPT_NAME"]
                              }, [""]]},
                           "/foo" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "foo",
                                "x-pathinfo" => env["PATH_INFO"],
                                "x-scriptname" => env["SCRIPT_NAME"]
                              }, [""]]}
                           ))

    res = Rack::MockRequest.new(map).get("/http://example.org/bar")
    res.must_be :ok?
    res["x-position"].must_equal "root"
    res["x-pathinfo"].must_equal "/http://example.org/bar"
    res["x-scriptname"].must_equal ""
  end

  it "not be case sensitive with hosts" do
    map = Rack::Lint.new(Rack::URLMap.new("http://example.org/" => lambda { |env|
                             [200,
                              { "content-type" => "text/plain",
                                "x-position" => "root",
                                "x-pathinfo" => env["PATH_INFO"],
                                "x-scriptname" => env["SCRIPT_NAME"]
                              }, [""]]}
                           ))

    res = Rack::MockRequest.new(map).get("http://example.org/")
    res.must_be :ok?
    res["x-position"].must_equal "root"
    res["x-pathinfo"].must_equal "/"
    res["x-scriptname"].must_equal ""

    res = Rack::MockRequest.new(map).get("http://EXAMPLE.ORG/")
    res.must_be :ok?
    res["x-position"].must_equal "root"
    res["x-pathinfo"].must_equal "/"
    res["x-scriptname"].must_equal ""
  end

  it "canonicalizes percent-encoded paths and dot segments when dispatching" do
    echo = lambda { |position|
      lambda { |env|
        [200, {
          "content-type" => "text/plain",
          "x-position" => position,
          "x-scriptname" => env["SCRIPT_NAME"],
          "x-pathinfo" => env["PATH_INFO"]
        }, [""]]
      }
    }

    map = Rack::Lint.new(Rack::URLMap.new(
      "/" => echo.call("root"),
      "/admin" => echo.call("admin"),
      "/public" => echo.call("public")
    ))
    req = Rack::MockRequest.new(map)

    [
      ["/%61dmin/secret.txt", "admin", "/admin", "/secret.txt"],
      ["/admin%2Fsecret.txt", "admin", "/admin", "/secret.txt"],
      ["/./admin/secret.txt", "admin", "/admin", "/secret.txt"],
      ["/x/../admin/secret.txt", "admin", "/admin", "/secret.txt"],
      ["/public/../admin/secret.txt", "admin", "/admin", "/secret.txt"],
      ["/public/%2e%2e/admin/secret.txt", "admin", "/admin", "/secret.txt"],
      ["/%61dmin", "admin", "/admin", ""],
      ["/%61dmin/", "admin", "/admin", "/"],
      ["/%61dmin/sub/", "admin", "/admin", "/sub/"],
      ["/admin/..", "root", "", "/admin/.."],
      ["/admin/foo/../bar", "admin", "/admin", "/bar"],
      ["/admin/foo/..", "admin", "/admin", ""],
      ["/admin/foo/../", "admin", "/admin", "/"],
      ["/admin/foo%20bar", "admin", "/admin", "/foo%20bar"],
      ["/%61dmin/foo%20bar", "admin", "/admin", "/foo%20bar"],
      ["/%61dmin/foo%23bar", "admin", "/admin", "/foo%23bar"],
      ["/%61dmin/a%2Fb", "admin", "/admin", "/a%2Fb"],
      ["/admin/foo..bar/baz", "admin", "/admin", "/foo..bar/baz"]
    ].each do |path, expected_pos, expected_script, expected_path|
      res = req.get(path)
      res.must_be :ok?
      res["x-position"].must_equal expected_pos
      res["x-scriptname"].must_equal expected_script
      res["x-pathinfo"].must_equal expected_path
    end
  end

  it "preserves remaining path encoding for mounted Rack::Files and nested Lint apps" do
    require "tmpdir"
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "100%20.txt"), "encoded")
      File.write(File.join(dir, "100 .txt"), "decoded")

      files_map = Rack::Lint.new(Rack::URLMap.new(
        "/books" => Rack::Lint.new(Rack::Files.new(dir))
      ))
      req = Rack::MockRequest.new(files_map)

      res1 = req.get("/books/100%2520.txt")
      res1.must_be :ok?
      res1.body.must_equal "encoded"

      res2 = req.get("/%62ooks/100%2520.txt")
      res2.must_be :ok?
      res2.body.must_equal "encoded"
    end

    inner = Rack::Lint.new(lambda { |env|
      [200, { "content-type" => "text/plain", "x-pathinfo" => env["PATH_INFO"] }, [""]]
    })
    nested = Rack::Lint.new(Rack::URLMap.new("/admin" => Rack::URLMap.new("/sub" => inner)))
    res = Rack::MockRequest.new(nested).get("/%61dmin/%73ub/item%231")
    res.must_be :ok?
    res["x-pathinfo"].must_equal "/item%231"
  end

  it "supports percent-encoded and binary mount locations without encoding errors" do
    echo = lambda { |env|
      [200, { "content-type" => "text/plain", "x-scriptname" => env["SCRIPT_NAME"], "x-pathinfo" => env["PATH_INFO"] }, [""]]
    }

    map = Rack::Lint.new(Rack::URLMap.new(
      "/my%20books" => echo,
      "/caf%C3%A9" => echo,
      "/b\xC3\xA9".b => echo,
      "/" => echo
    ))
    req = Rack::MockRequest.new(map)

    res = req.get("/my%20books/1")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/my%20books"
    res["x-pathinfo"].must_equal "/1"

    res = req.get("/caf%C3%A9/menu")
    res.must_be :ok?
    res["x-scriptname"].must_equal "/caf%C3%A9"
    res["x-pathinfo"].must_equal "/menu"

    env = Rack::MockRequest.env_for("/b%C3%A9/item").merge("PATH_INFO" => "/b%C3%A9/item".dup.force_encoding(Encoding::UTF_8))
    status, headers, _ = map.call(env)
    status.must_equal 200
    headers["x-scriptname"].must_equal "/b\xC3\xA9".b
    headers["x-pathinfo"].must_equal "/item"

    # Invalid UTF-8 or null-byte escapes do not raise in URLMap and preserve HEAD semantics
    %w[/\xFF /%FF /%61dmin/%FF].each do |raw|
      next if raw.include?("\xFF")
      invalid_env = Rack::MockRequest.env_for("/", method: "HEAD").merge("PATH_INFO" => raw.dup.force_encoding(Encoding::UTF_8))
      status, _, body = map.call(invalid_env)
      status.must_equal 200
      body.each {}
      body.close if body.respond_to?(:close)
    end
  end

  it "supports mount locations containing percent-encoded slashes or dot segments" do
    echo = lambda { |position|
      lambda { |env|
        [200, {
          "content-type" => "text/plain",
          "x-position" => position,
          "x-scriptname" => env["SCRIPT_NAME"],
          "x-pathinfo" => env["PATH_INFO"]
        }, [""]]
      }
    }

    map = Rack::Lint.new(Rack::URLMap.new(
      "/a%2Fb" => echo.call("encoded_slash"),
      "/./foo" => echo.call("dot_mount"),
      "/%7Euser" => echo.call("tilde"),
      "/" => echo.call("root")
    ))
    req = Rack::MockRequest.new(map)

    res = req.get("/a%2Fb/c")
    res.must_be :ok?
    res["x-position"].must_equal "encoded_slash"
    res["x-scriptname"].must_equal "/a%2Fb"
    res["x-pathinfo"].must_equal "/c"

    res = req.get("/./foo/x")
    res.must_be :ok?
    res["x-position"].must_equal "dot_mount"
    res["x-scriptname"].must_equal "/./foo"
    res["x-pathinfo"].must_equal "/x"

    res = req.get("/~user/x")
    res.must_be :ok?
    res["x-position"].must_equal "tilde"
    res["x-scriptname"].must_equal "/%7Euser"
    res["x-pathinfo"].must_equal "/x"
  end

  it "not allow locations unless they start with /" do
    lambda do
      Rack::URLMap.new("a/" => lambda { |env| })
    end.must_raise ArgumentError
  end
end
