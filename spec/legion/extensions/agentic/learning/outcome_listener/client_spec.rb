# frozen_string_literal: true

require 'legion/extensions/agentic/learning/outcome_listener/client'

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
end
