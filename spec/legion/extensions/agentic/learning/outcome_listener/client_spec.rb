# frozen_string_literal: true

require 'legion/extensions/agentic/learning/outcome_listener/client'
require 'legion/extensions/agentic/learning/outcome_listener/actors/outcome_observer'

RSpec.describe Legion::Extensions::Agentic::Learning::OutcomeListener::Client do
  before { described_class.reset! }

  it 'responds to process_outcome' do
    client = described_class.new
    expect(client).to respond_to(:process_outcome)
  end

  it 'accepts task keywords with extra context and lets them override an existing positional envelope' do
    client = described_class.new
    payload = { runner_class: 'Legion::Extensions::Http::Runners::Get', function: 'fetch', status: 'task.completed' }.freeze
    expect(client.process_outcome(**payload, trace_id: 'one')).to include(success: true, outcome: true)
    expect(client.process_outcome(payload, status: 'task.failed', trace_id: 'two')).to include(success: true, outcome: false)
    expect(payload[:status]).to eq('task.completed')
  end

  it 'shares the helper lock and delivery history with direct runner dispatch across resets' do
    state = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState
    runner = Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener
    lock = state.outcome_mutex
    input = { runner_class: 'Legion::Extensions::Http::Runners::Get', function: 'fetch', status: 'task.completed', message_id: 'm-1' }
    2.times do
      expect(described_class.outcome_mutex).to equal(lock)
      expect(runner.process_outcome(**input)).to include(success: true)
      expect(described_class.new.process_outcome(**input)).to include(skipped: true, reason: :duplicate_outcome)
      expect(state.meta_client.meta_learning_stats[:episode_count]).to eq(1)
      described_class.reset!
      expect(state.processed_outcomes).to be_empty
    end
  end

  describe '.meta_client' do
    it 'returns a MetaLearning::Client' do
      expect(described_class.meta_client).to be_a(
        Legion::Extensions::Agentic::Learning::MetaLearning::Client
      )
    end

    it 'returns the same instance on repeated calls' do
      expect(described_class.meta_client).to equal(described_class.meta_client)
    end
  end

  describe '.scaffolding_client' do
    it 'returns a Scaffolding::Client' do
      expect(described_class.scaffolding_client).to be_a(
        Legion::Extensions::Agentic::Learning::Scaffolding::Client
      )
    end

    it 'returns the same instance on repeated calls' do
      expect(described_class.scaffolding_client).to equal(described_class.scaffolding_client)
    end
  end

  describe '.learning_rate_client' do
    it 'returns a LearningRate::Client' do
      expect(described_class.learning_rate_client).to be_a(
        Legion::Extensions::Agentic::Learning::LearningRate::Client
      )
    end

    it 'returns the same instance on repeated calls' do
      expect(described_class.learning_rate_client).to equal(described_class.learning_rate_client)
    end
  end

  describe '.domain_map' do
    it 'returns an empty hash initially' do
      expect(described_class.domain_map).to eq({})
    end

    it 'persists entries across calls' do
      described_class.domain_map['test'] = 'id-123'
      expect(described_class.domain_map['test']).to eq('id-123')
    end
  end

  describe '.reset!' do
    it 'clears all shared state' do
      previous_meta = described_class.meta_client
      previous_scaffolding = described_class.scaffolding_client
      previous_rate = described_class.learning_rate_client
      described_class.domain_map['test'] = 'id'
      described_class.processed_outcomes['example'] = { success: true }

      described_class.reset!

      expect(described_class.domain_map).to eq({})
      expect(described_class.processed_outcomes).to be_empty
      expect(described_class.meta_client).not_to equal(previous_meta)
      expect(described_class.scaffolding_client).not_to equal(previous_scaffolding)
      expect(described_class.learning_rate_client).not_to equal(previous_rate)
    end
  end

  describe 'local committed-event registration' do
    include_context 'isolated learning settings'

    let(:state) { Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState }
    let(:callbacks) { Hash.new { |events, name| events[name] = [] } }
    let(:jobs) { [] }
    let(:event) do
      { event: 'task.completed', status: 'task.completed', event_id: 'a' * 64,
        runner_class: 'Legion::Extensions::Garden::Runners::Seeds', function: 'grow', task_id: 41, attempt_id: 'attempt-1',
        task_reference: { task_id: 41, attempt_id: 'attempt-1', scope_sha256: 'b' * 64 } }
    end

    before do
      stub_const('Legion::Events', Module.new)
      stub_const('Legion::Dispatch', Module.new)
      stub_const('Legion::Runner', Module.new)
      allow(Legion::Events).to receive(:on) { |name, &callback|
        callbacks[name] << callback
        callback
      }
      allow(Legion::Events).to receive(:off) { |name, callback| callbacks[name].delete(callback) }
      allow(Legion::Dispatch).to receive(:submit) { |&job|
        jobs << job
        true
      }
      allow(Legion::Runner).to receive(:run).and_return(success: true)
    end

    after do
      state.stop_observing!(registration: @registration) if @registration
      jobs.each(&:call)
    end

    it 'starts by default and preserves explicit false and invalid activation overrides' do
      @registration = state.start_observing!
      expect(@registration).to be_a(Concurrent::AtomicReference)
      expect(callbacks.values.map(&:size)).to eq([1, 1])
      expect(state.stop_observing!(registration: @registration)).to be(true)
      @registration = nil

      learning[:outcome_listener][:local_events_enabled] = false
      expect(state.start_observing!).to be_nil
      expect(callbacks.values).to all(be_empty)
      learning[:outcome_listener][:local_events_enabled] = 'true'
      expect(state.start_observing!).to be_nil
      expect(Legion::Events).not_to have_received(:on)
    end

    it 'replaces only its own handles and preserves the actual operation through bounded native dispatch' do
      learning[:outcome_listener].merge!(local_events_enabled: true, history_limit: 1)
      first = state.start_observing!
      expect(state.start_observing!).to equal(first)
      retired = callbacks.fetch('task.completed').first
      @registration = Concurrent::AtomicReference.new
      expect(state.start_observing!(registration: @registration)).to equal(@registration)
      state.stop_observing!(registration: first)
      expect(callbacks.values.map(&:size)).to eq([1, 1])
      retired.call(event)
      expect(jobs).to be_empty

      current = callbacks.fetch('task.completed').first
      current.call(event)
      current.call(event)
      current.call(event.merge(event_id: 'c' * 64))
      expect(jobs.size).to eq(1)
      jobs.shift.call
      expect(Legion::Runner).to have_received(:run).with(
        runner_class: Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener,
        function: :process_outcome, generate_task: false, check_subtask: false,
        args: { runner_class: event[:runner_class], function: 'grow', status: 'task.completed', message_id: event[:event_id],
                source_agent: learning[:outcome_listener][:observer_source], task_reference: event[:task_reference] }
      )
      current.call(event.merge(event_id: 'c' * 64))
      expect(jobs.size).to eq(1)
      state.stop_observing!(registration: @registration)
      expect(callbacks.values).to all(be_empty)
      current.call(event)
      expect(jobs.size).to eq(1)
    end

    it 'releases rejected submissions and refuses inconsistent, private and self-generated events' do
      learning[:outcome_listener][:local_events_enabled] = true
      @registration = state.start_observing!
      callback = callbacks.fetch('task.failed').first
      invalid = [event, event.merge(event: 'task.failed', status: 'task.failed', gaia_private: true),
                 event.merge(event: 'task.failed', status: 'task.failed', incognito: true),
                 event.merge(event: 'task.failed', status: 'task.failed', context: { access_scope: 'team' }),
                 event.merge(event: 'task.failed', status: 'task.failed', runner_class: Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener.to_s)]
      invalid.each { |payload| callback.call(payload) }
      expect(jobs).to be_empty
      failed = event.merge(event: 'task.failed', status: 'task.exception')
      allow(Legion::Dispatch).to receive(:submit).and_return(false)
      callback.call(failed)
      allow(Legion::Dispatch).to receive(:submit) { |&job|
        jobs << job
        true
      }
      callback.call(failed)
      expect(jobs.size).to eq(1)
      jobs.first.call
      expect(Legion::Runner).to have_received(:run).with(hash_including(args: hash_including(function: 'grow', status: 'task.exception')))
    end

    it 'enables the native Once actor by default and respects explicit false and cancellation' do
      actor_class = Legion::Extensions::Agentic::Learning::OutcomeListener::Actor::OutcomeObserver
      expect(actor_class.superclass).to eq(Legion::Extensions::Actors::Once)
      expect(actor_class.actor_options).to eq(use_runner: false, generate_task: false, check_subtask: false, remote_invocable: false)
      actor = actor_class.new
      expect(actor.enabled?).to be(true)
      expect(actor.runner_class).to eq(actor_class)
      expect(actor.runner_function).to eq(:action)
      expect(actor.args).to eq({})
      learning[:outcome_listener][:local_events_enabled] = false
      expect(actor.enabled?).to be(false)
      actor.cancel
      actor.action
      expect(callbacks).to be_empty
      expect(actor.instance_variable_get(:@once_cancelled)).to be(true)
    end

    it 'detaches a partial registration on runtime failure and propagates programming errors' do
      learning[:outcome_listener][:local_events_enabled] = true
      failure = IOError.new('event source unavailable')
      allow(Legion::Events).to receive(:on).with('task.failed').and_raise(failure)
      expect(state).to receive(:handle_exception).with(failure, level: :warn, operation: :start_outcome_observation)
      expect(state.start_observing!).to be_nil
      expect(callbacks.values).to all(be_empty)
      allow(Legion::Events).to receive(:on).with('task.failed').and_raise(ArgumentError)
      expect { state.start_observing! }.to raise_error(ArgumentError)
      expect(callbacks.values).to all(be_empty)
    end

    it 'retires a cancellation racing subscription and cannot detach a newer actor registration' do
      learning[:outcome_listener][:local_events_enabled] = true
      actor_class = Legion::Extensions::Agentic::Learning::OutcomeListener::Actor::OutcomeObserver
      actor = actor_class.new
      paused = Queue.new
      release = Queue.new
      allow(Legion::Events).to receive(:on) do |name, &callback|
        callbacks[name] << callback
        if name == 'task.failed'
          paused << true
          release.pop
        end
        callback
      end
      setup = Thread.new { actor.action }
      expect(paused.pop(timeout: 4)).to be(true)
      actor.cancel
      release << true
      expect(setup.join(4)).not_to be_nil
      expect(callbacks.values).to all(be_empty)
      allow(Legion::Events).to receive(:on) { |name, &callback|
        callbacks[name] << callback
        callback
      }
      current = actor_class.new
      current.action
      current.action
      actor.cancel
      expect(callbacks.values.map(&:size)).to eq([1, 1])
      current.cancel
      expect(callbacks.values).to all(be_empty)
    ensure
      release&.push(true)
      setup&.join(4)
      current&.cancel
    end
  end
end
