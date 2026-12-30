# frozen_string_literal: true

require 'lograge/log_subscribers/action_controller'
require 'active_support'
require 'active_support/notifications'
require 'active_support/core_ext/string'
require 'logger'
require 'active_record'
require 'rails'

describe Lograge::LogSubscribers::ActionController do
  let(:log_output) { StringIO.new }
  let(:logger) do
    Logger.new(log_output).tap { |logger| logger.formatter = ->(_, _, _, msg) { msg } }
  end

  let(:subscriber) { Lograge::LogSubscribers::ActionController.new }
  let(:event_params) { { 'foo' => 'bar' } }

  let(:event) do
    ActiveSupport::Notifications::Event.new(
      'process_action.action_controller',
      Time.now,
      Time.now,
      2,
      status: 200,
      controller: 'HomeController',
      action: 'index',
      format: 'application/json',
      method: 'GET',
      path: '/home?foo=bar',
      params: event_params,
      db_runtime: 0.02,
      view_runtime: 0.01
    )
  end

  before { Lograge.logger = logger }

  context 'with custom_options configured for cee output' do
    before do
      Lograge.formatter = ->(data) { "My test: #{JSON.dump(data)}" }
    end

    it 'combines the hash properly for the output' do
      Lograge.custom_options = { data: 'value' }
      subscriber.process_action(event)
      expect(log_output.string).to match(/^My test: {.*"data"\s*:\s*"value"/)
    end

    it 'combines the output of a lambda properly' do
      Lograge.custom_options = ->(_event) { { data: 'value' } }

      subscriber.process_action(event)
      expect(log_output.string).to match(/^My test: {.*"data"\s*:\s*"value"/)
    end

    it 'works when the method returns nil' do
      Lograge.custom_options = ->(_event) {}

      subscriber.process_action(event)
      expect(log_output.string).to be_present
    end
  end

  context 'when processing a redirect' do
    let(:redirect_event) do
      ActiveSupport::Notifications::Event.new(
        'redirect_to.action_controller',
        Time.now,
        Time.now,
        1,
        location: 'http://example.com',
        status: 302
      )
    end

    it 'stores the location in a thread local variable' do
      subscriber.redirect_to(redirect_event)
      expect(RequestStore.store[:lograge_location]).to eq('http://example.com')
    end
  end

  context 'when processing unpermitted parameters' do
    let(:unpermitted_parameters_event) do
      ActiveSupport::Notifications::Event.new(
        'unpermitted_parameters.action_controller',
        Time.now,
        Time.now,
        1,
        keys: %w[foo bar]
      )
    end

    it 'stores the parameters in a thread local variable' do
      subscriber.unpermitted_parameters(unpermitted_parameters_event)
      expect(RequestStore.store[:lograge_unpermitted_params]).to eq(%w[foo bar])
    end
  end

  context 'when processing an action with lograge output' do
    before do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
    end

    it 'includes the URL in the log output' do
      subscriber.process_action(event)
      expect(log_output.string).to include('/home')
    end

    it 'does not include the query string in the url' do
      subscriber.process_action(event)
      expect(log_output.string).not_to include('?foo=bar')
    end

    it 'starts the log line with the HTTP method' do
      subscriber.process_action(event)
      expect(log_output.string).to match(/^method=GET /)
    end

    it 'includes the status code' do
      subscriber.process_action(event)
      expect(log_output.string).to include('status=200 ')
    end

    it 'includes the controller and action' do
      subscriber.process_action(event)
      expect(log_output.string).to include('controller=HomeController action=index')
    end

    it 'includes the duration' do
      subscriber.process_action(event)
      expect(log_output.string).to match(/duration=[.0-9]{4,4} /)
    end

    it 'includes the view rendering time' do
      subscriber.process_action(event)
      expect(log_output.string).to match(/view=0.01 /)
    end

    it 'includes the database rendering time' do
      subscriber.process_action(event)
      expect(log_output.string).to match(/db=0.02/)
    end

    context 'when an `ActiveRecord::RecordNotFound` is raised' do
      let(:exception) { 'ActiveRecord::RecordNotFound' }

      around do |example|
        original_rescue_responses = ActionDispatch::ExceptionWrapper.rescue_responses
        ActionDispatch::ExceptionWrapper.rescue_responses =
          original_rescue_responses.merge(exception => :not_found)
        example.run
      ensure
        ActionDispatch::ExceptionWrapper.rescue_responses = original_rescue_responses
      end

      before do
        event.payload[:exception] = [exception, 'Record not found']
        event.payload[:status] = nil
      end

      it 'adds a 404 status' do
        subscriber.process_action(event)
        expect(log_output.string).to match(/status=404 /)
        expect(log_output.string).to match(
          /error='ActiveRecord::RecordNotFound: Record not found' /
        )
      end
    end

    it 'returns an unknown status when no status or exception is found' do
      event.payload[:status] = nil
      event.payload[:exception] = nil
      subscriber.process_action(event)
      expect(log_output.string).to match(/status=0 /)
    end

    context 'with a redirect' do
      before do
        RequestStore.store[:lograge_location] = 'http://www.example.com?key=value'
      end

      it 'adds the location to the log line' do
        subscriber.process_action(event)
        expect(log_output.string).to match(%r{location=http://www.example.com})
      end

      it 'removes the thread local variable' do
        subscriber.process_action(event)
        expect(RequestStore.store[:lograge_location]).to be_nil
      end
    end

    it 'does not include a location by default' do
      subscriber.process_action(event)
      expect(log_output.string).to_not include('location=')
    end

    context 'with unpermitted_parameters' do
      before do
        RequestStore.store[:lograge_unpermitted_params] = %w[florb blarf]
      end

      it 'adds the unpermitted_params to the log line' do
        subscriber.process_action(event)
        expect(log_output.string).to include('unpermitted_params=["florb", "blarf"]')
      end

      it 'removes the thread local variable' do
        subscriber.process_action(event)
        expect(RequestStore.store[:lograge_unpermitted_params]).to be_nil
      end
    end

    it 'does not include unpermitted_params by default' do
      subscriber.process_action(event)
      expect(log_output.string).to_not include('unpermitted_params=')
    end

    context 'with memory allocations' do
      it 'includes allocations when available' do
        event_with_allocations = event.dup
        event_with_allocations.define_singleton_method :allocations do
          231
        end

        subscriber.process_action(event_with_allocations)
        expect(log_output.string).to match(/allocations=231/)
      end

      it 'fails gracefully when allocations are unavailable' do
        event_without_allocations = event.dup
        if event_without_allocations.respond_to? :allocations
          event_without_allocations.instance_eval('undef :allocations', __FILE__, __LINE__)
        end

        subscriber.process_action(event_without_allocations)
        expect(log_output.string).to_not match(/allocations=/)
      end
    end
  end

  context 'with custom_options configured for lograge output' do
    before do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
    end

    it 'combines the hash properly for the output' do
      Lograge.custom_options = { data: 'value' }
      subscriber.process_action(event)
      expect(log_output.string).to match(/ data=value/)
    end

    it 'combines the output of a lambda properly' do
      Lograge.custom_options = ->(_event) { { data: 'value' } }

      subscriber.process_action(event)
      expect(log_output.string).to match(/ data=value/)
    end
    it 'works when the method returns nil' do
      Lograge.custom_options = ->(_event) {}

      subscriber.process_action(event)
      expect(log_output.string).to be_present
    end
  end

  context 'when event payload includes a "custom_payload"' do
    before do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
    end

    it 'incorporates the payload correctly' do
      event.payload[:custom_payload] = { data: 'value' }

      subscriber.process_action(event)
      expect(log_output.string).to match(/ data=value/)
    end

    it 'works when custom_payload is nil' do
      event.payload[:custom_payload] = nil

      subscriber.process_action(event)
      expect(log_output.string).to be_present
    end
  end

  context 'when custom data uses String keys that match built-in Symbol keys' do
    after { Lograge.custom_options = nil }

    it 'overrides the built-in value instead of logging the key twice' do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
      Lograge.custom_options = { 'controller' => 'home' }

      subscriber.process_action(event)

      expect(log_output.string).to include(' controller=home ')
      expect(log_output.string.scan('controller=').size).to eq(1)
    end

    it 'produces JSON without duplicate keys' do
      Lograge.formatter = Lograge::Formatters::Json.new
      Lograge.custom_options = ->(_event) { { 'status' => 'ok' } }

      subscriber.process_action(event)

      expect(log_output.string.scan('"status"').size).to eq(1)
      expect(JSON.parse(log_output.string)).to include('status' => 'ok', 'controller' => 'HomeController')
    end

    it 'lets custom_payload override custom_options regardless of key type' do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
      Lograge.custom_options = { data: 'from_options' }
      event.payload[:custom_payload] = { 'data' => 'from_payload' }

      subscriber.process_action(event)

      expect(log_output.string).to include('data=from_payload')
      expect(log_output.string).not_to include('data=from_options')
    end

    it 'does not modify a custom_options Hash' do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
      options = { data: 'value' }.freeze
      Lograge.custom_options = options
      event.payload[:custom_payload] = { 'data' => 'other' }

      subscriber.process_action(event)

      expect(options).to eq(data: 'value')
    end
  end

  context 'with before_format configured for lograge output' do
    before do
      Lograge.formatter = Lograge::Formatters::KeyValue.new
      Lograge.before_format = nil
    end

    it 'outputs correctly' do
      Lograge.before_format = ->(data, payload) { Hash[*data.first].merge(Hash[*payload.first]) }

      subscriber.process_action(event)

      expect(log_output.string).to include('method=GET')
      expect(log_output.string).to include('status=200')
    end
    it 'works if the method returns nil' do
      Lograge.before_format = ->(_data, _payload) {}

      subscriber.process_action(event)
      expect(log_output.string).to be_present
    end
  end

  context 'with ignore configured' do
    before do
      Lograge.ignore_nothing
    end

    it 'does not log ignored controller actions given a single ignored action' do
      Lograge.ignore_actions 'HomeController#index'
      subscriber.process_action(event)
      expect(log_output.string).to be_blank
    end

    it 'does not log ignored controller actions given a single ignored action after a custom ignore' do
      Lograge.ignore(->(_event) { false })

      Lograge.ignore_actions 'HomeController#index'
      subscriber.process_action(event)
      expect(log_output.string).to be_blank
    end

    it 'logs non-ignored controller actions given a single ignored action' do
      Lograge.ignore_actions 'FooController#bar'
      subscriber.process_action(event)
      expect(log_output.string).to be_present
    end

    it 'does not log ignored controller actions given multiple ignored actions' do
      Lograge.ignore_actions ['FooController#bar', 'HomeController#index', 'BarController#foo']
      subscriber.process_action(event)
      expect(log_output.string).to be_blank
    end

    it 'logs non-ignored controller actions given multiple ignored actions' do
      Lograge.ignore_actions ['FooController#bar', 'BarController#foo']
      subscriber.process_action(event)
      expect(log_output.string).to_not be_blank
    end

    it 'does not log ignored events' do
      Lograge.ignore(->(event) { event.payload[:method] == 'GET' })

      subscriber.process_action(event)
      expect(log_output.string).to be_blank
    end

    it 'logs non-ignored events' do
      Lograge.ignore(->(event) { event.payload[:method] == 'foo' })

      subscriber.process_action(event)
      expect(log_output.string).not_to be_blank
    end

    it 'does not choke on nil ignore_actions input' do
      Lograge.ignore_actions nil
      subscriber.process_action(event)
      expect(log_output.string).not_to be_blank
    end

    it 'does not choke on nil ignore input' do
      Lograge.ignore nil
      subscriber.process_action(event)
      expect(log_output.string).not_to be_blank
    end
  end

  context 'with a status code that is set in log_process_action (devise)' do
    it 'returns the correct status code' do
      allow(::ActionController::Base).to receive(:log_process_action) { |payload| payload[:status] = 401 }
      event.payload[:status] = nil
      subscriber.process_action(event)
      expect(log_output.string).to match(/status=401 /)
    end
  end

  it "will fallback to ActiveSupport's logger if one isn't configured" do
    Lograge.formatter = Lograge::Formatters::KeyValue.new
    Lograge.logger = nil
    ActiveSupport::LogSubscriber.logger = logger

    subscriber.process_action(event)

    expect(log_output.string).to be_present
  end
end
