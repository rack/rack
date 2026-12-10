# frozen_string_literal: true

require_relative 'helper'

separate_testing do
  require_relative '../lib/rack/events'
end

module Rack
  class TestEvents < Minitest::Test
    class EventMiddleware
      attr_reader :events

      def initialize(events)
        @events = events
      end

      def on_start(req, res)
        events << [self, __method__]
      end

      def on_commit(req, res)
        events << [self, __method__]
      end

      def on_send(req, res)
        events << [self, __method__]
      end

      def on_finish(req, res)
        events << [self, __method__]
      end

      def on_error(req, res, e)
        events << [self, __method__]
      end
    end

    def test_events_fire
      events = []
      ret = [200, {}, []]
      app = lambda { |env| events << [app, :call]; ret }
      se = EventMiddleware.new events
      e = Events.new app, [se]
      triple = e.call({})
      response_body = []
      triple[2].each { |x| response_body << x }
      triple[2].close
      triple[2] = response_body
      assert_equal ret, triple
      assert_equal [[se, :on_start],
                    [app, :call],
                    [se, :on_commit],
                    [se, :on_send],
                    [se, :on_finish],
      ], events
    end

    def test_send_and_finish_are_not_run_until_body_is_sent
      events = []
      ret = [200, {}, []]
      app = lambda { |env| events << [app, :call]; ret }
      se = EventMiddleware.new events
      e = Events.new app, [se]
      e.call({})
      assert_equal [[se, :on_start],
                    [app, :call],
                    [se, :on_commit],
      ], events
    end

    def test_send_is_called_on_each
      events = []
      ret = [200, {}, []]
      app = lambda { |env| events << [app, :call]; ret }
      se = EventMiddleware.new events
      e = Events.new app, [se]
      triple = e.call({})
      triple[2].each { |x| }
      assert_equal [[se, :on_start],
                    [app, :call],
                    [se, :on_commit],
                    [se, :on_send],
      ], events
    end

    def test_send_is_called_on_call
      events = []
      ret = [200, {}, lambda { |stream| stream.close }]
      app = lambda { |env| events << [app, :call]; ret }
      se = EventMiddleware.new events
      e = Events.new app, [se]
      triple = e.call({})
      triple[2].call(StringIO.new)
      assert_equal [[se, :on_start],
                    [app, :call],
                    [se, :on_commit],
                    [se, :on_send],
      ], events
    end

    def test_finish_is_called_on_close
      events = []
      ret = [200, {}, []]
      app = lambda { |env| events << [app, :call]; ret }
      se = EventMiddleware.new events
      e = Events.new app, [se]
      triple = e.call({})
      triple[2].each { |x| }
      triple[2].close
      assert_equal [[se, :on_start],
                    [app, :call],
                    [se, :on_commit],
                    [se, :on_send],
                    [se, :on_finish],
      ], events
    end

    def test_finish_is_called_in_reverse_order
      events = []
      ret = [200, {}, []]
      app = lambda { |env| events << [app, :call]; ret }
      se1 = EventMiddleware.new events
      se2 = EventMiddleware.new events
      se3 = EventMiddleware.new events

      e = Events.new app, [se1, se2, se3]
      triple = e.call({})
      triple[2].each { |x| }
      triple[2].close

      groups = events.group_by { |x| x.last }
      assert_equal groups[:on_start].map(&:first), groups[:on_finish].map(&:first).reverse
      assert_equal groups[:on_commit].map(&:first), groups[:on_finish].map(&:first)
      assert_equal groups[:on_send].map(&:first), groups[:on_finish].map(&:first)
    end

    def test_finish_is_called_if_there_is_an_exception
      events = []
      app = lambda { |env| raise }
      se = EventMiddleware.new events
      e = Events.new app, [se]
      assert_raises(RuntimeError) do
        e.call({})
      end
      assert_equal [[se, :on_start],
                    [se, :on_error],
                    [se, :on_finish],
      ], events
    end

    def test_body_is_closed_if_on_commit_raises
      events = []
      closed = false
      app = lambda { |env| [200, {}, BodyProxy.new([]) { closed = true }] }
      se = EventMiddleware.new events
      def se.on_commit(req, res); raise; end
      e = Events.new app, [se]
      assert_raises(RuntimeError) do
        e.call({})
      end
      assert closed
      assert_equal [[se, :on_start],
                    [se, :on_error],
                    [se, :on_finish],
      ], events
    end

    def test_finish_is_called_if_on_start_raises
      events = []
      app = lambda { |env| [200, {}, []] }
      se1 = EventMiddleware.new events
      se2 = EventMiddleware.new events
      def se2.on_start(req, res); raise; end
      e = Events.new app, [se1, se2]
      assert_raises(RuntimeError) do
        e.call({})
      end
      assert_equal [[se1, :on_start],
                    [se2, :on_error],
                    [se1, :on_error],
                    [se2, :on_finish],
                    [se1, :on_finish],
      ], events
    end

    def test_finish_is_called_if_on_error_raises
      events = []
      app = lambda { |env| raise }
      se1 = EventMiddleware.new events
      se2 = EventMiddleware.new events
      def se2.on_error(req, res, e); raise; end
      e = Events.new app, [se1, se2]
      assert_raises(RuntimeError) do
        e.call({})
      end
      assert_equal [[se1, :on_start],
                    [se2, :on_start],
                    [se2, :on_finish],
                    [se1, :on_finish],
      ], events
    end

    def test_evented_body_proxy_respond_to_each_matches_body
      app = lambda { |env| [200, {}, lambda { |stream| stream.close }] }
      e = Events.new app, []
      triple = e.call({})
      refute triple[2].respond_to?(:each)
    end

    def test_evented_body_proxy_respond_to_other_methods
      app = lambda { |env| [200, {}, []] }
      e = Events.new app, []
      triple = e.call({})
      assert triple[2].respond_to?(:close)
      refute triple[2].respond_to?(:nonexistent_method)
    end
  end
end
