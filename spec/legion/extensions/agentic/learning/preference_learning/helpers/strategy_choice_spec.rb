# frozen_string_literal: true

require 'legion/extensions/agentic/learning/preference_learning/helpers/strategy_choice'

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::StrategyChoice do
  include_context 'isolated learning settings'

  let(:preferences) { learning[:preference_learning] }
  let(:task) { 'release_review' }
  let(:options) { %w[compatibility rollback verification] }

  def rated(id:, action: 'rollback', outcome: 'accepted', **extra)
    { id: id, task: task, action: action, outcome: outcome, source: :human }.merge(extra)
  end

  def comparison(id:, winner: :rollback, loser: :compatibility, **extra)
    { id: id, task: task, winner: winner, loser: loser }.merge(extra)
  end

  def choose(events:, **)
    described_class.choose(task: task, options: options, evidence: events, **)
  end

  describe '.choose' do
    it 'reports support without retaining offered labels, owner or judgment IDs in the log' do
      messages = []
      allow(described_class.log).to receive(:debug) { |message| messages << message }
      allow(described_class.log).to receive(:info) { |message| messages << message }
      owner = { agent_id: 'local-agent', identity: 'local-reader' }
      votes = [rated(id: 'private-first', **owner), rated(id: 'private-second', **owner)]
      expect(choose(events: votes, **owner)).to include(status: :chosen)
      expect(messages.first).to include('eligible=2')
      expect(messages.last).to include('confidence=', 'duration_ms=')
      expect(messages.inspect).not_to include('rollback', 'local-agent', 'local-reader', 'private-first')
    end

    it 'exposes a stateless helper and reads learning settings only once for an entire replay' do
      expect(described_class).to be_an_instance_of(Module)
      expect(described_class).to respond_to(:choose, :active_events, :preference, :replay, :decision)
      expect(Legion::Extensions::Agentic::Learning).to receive(:settings).once.and_call_original

      result = choose(events: [rated(id: 'one'), rated(id: 'two')])
      expect(result.keys).to contain_exactly(:status, :choice, :reason, :confidence, :ranked, :evidence_ids)
      expect(result).to include(status: :chosen, choice: 'rollback', reason: :human_preference, confidence: 0.28)
    end

    it 'keeps the same scores when the underlying settings change during replay' do
      votes = [rated(id: 'one'), rated(id: 'two')]
      original = choose(events: votes)
      allow(described_class).to receive(:active_events).and_wrap_original do |method, **args|
        preferences[:win_boost] = 0
        method.call(**args)
      end
      expect(choose(events: votes)).to eq(original)
      expect(choose(events: votes)).to include(status: :abstained)
      expect(preferences).not_to be_frozen
    end

    context 'with configured strategy thresholds' do
      it 'applies the same capacity to distinct offered labels, including a zero limit' do
        votes = [rated(id: 'a'), rated(id: 'b')]
        preferences[:max_options] = 1
        expect(choose(events: votes, options: [:rollback, 'rollback'])).to include(choice: 'rollback')
        expect(choose(events: votes, options: %i[rollback verification], max_options: 2)).to include(reason: :invalid_options)
        preferences[:max_options] = 0
        expect(choose(events: votes, options: [:rollback])).to include(reason: :invalid_options)
        preferences[:max_options] = -1
        expect { choose(events: votes) }.to raise_error(ArgumentError, /max_options/)
      end

      it 'accepts a larger set only when configured and still orders each unique action once' do
        actions = Array.new(201) { |index| "action_#{index}" }
        expect(choose(events: [], options: actions)).to include(reason: :invalid_options)
        preferences[:max_options] = 201
        result = choose(events: [], options: actions + actions)
        expect(result[:ranked].map { |item| item[:action] }).to eq(actions.sort)
      end

      it 'keeps only recent eligible receipts and blocks replays even after eviction' do
        preferences[:strategy_window] = 3
        earlier = rated(id: 'old', action: 'compatibility')
        retained = %w[a b c].map { |id| rated(id: id) }
        ignored = [rated(id: 'tool', source: :tool), earlier, rated(id: 'late', supersedes: 'old')]
        result = choose(events: [earlier] + retained + ignored)
        expect(result).to include(choice: 'rollback', evidence_ids: %w[a b c])
        expect(result[:ranked].first).to include(wins: 3, losses: 0, evidence_ids: %w[a b c])
      end

      it 'requires the configured number of fresh wins after a rejection' do
        preferences.merge!(strategy_window: 6, min_wins: 3)
        events = [rated(id: 'a'), rated(id: 'b'), rated(id: 'veto', outcome: :rejected), rated(id: 'c'), rated(id: 'd')]
        expect(choose(events: events, min_wins: 1)).to include(choice: nil, reason: :insufficient_support)
        expect(choose(events: events + [rated(id: 'e')])).to include(status: :chosen, choice: 'rollback')
      end

      it 'requires the configured margin and includes the exact threshold' do
        votes = [rated(id: 'a'), rated(id: 'b')]
        preferences[:min_margin] = 0.15
        expect(choose(events: votes, min_margin: 0)).to include(status: :abstained, reason: :uncertain)
        preferences[:min_margin] = 0.14
        expect(choose(events: votes)).to include(status: :chosen, choice: 'rollback', confidence: 0.28)
      end
    end

    it 'uses the configured neutral score and decision decay independently of background decay' do
      preferences.merge!(default_preference: 0.2, preference_ceiling: 0.9, win_boost: 0.1, decay_rate: 1.0, decision_decay: 0.0)
      votes = [rated(id: 'a'), rated(id: 'b')]
      expect(choose(events: votes, options: [:rollback])).to include(choice: 'rollback', confidence: 0.285714)
      expect(choose(events: votes)[:ranked].first[:score]).to eq(0.4)
      preferences[:decision_decay] = 1.0
      expect(choose(events: votes)[:ranked].first[:score]).to eq(0.3)
      preferences[:decision_decay] = 0.0
      expect(choose(events: Array.new(12) { |id| rated(id: id) })).to include(confidence: 1.0)
    end

    it 'ranks only offered actions, and attributes each comparison to both sides' do
      result = choose(events: [comparison(id: 'c1'), comparison(id: 'c2')])
      expect(result).to include(status: :chosen, choice: 'rollback', evidence_ids: %w[c1 c2])
      expect(result[:confidence]).to be_between(0, 1).exclusive
      expect(result[:ranked]).to match([
                                         include(action: 'rollback', wins: 2, losses: 0, evidence_ids: %w[c1 c2]),
                                         include(action: 'verification', score: 0.5, wins: 0, losses: 0, evidence_ids: []),
                                         include(action: 'compatibility', wins: 0, losses: 2, evidence_ids: %w[c1 c2])
                                       ])
    end

    it 'learns a single accepted action without pretending unshown alternatives lost' do
      result = choose(events: [rated(id: 'a'), rated(id: 'b')])
      expect(result[:choice]).to eq('rollback')
      expect(result[:ranked].drop(1)).to all(include(score: 0.5, wins: 0, losses: 0, evidence_ids: []))
      expect(choose(events: [rated(id: 'a'), rated(id: 'b')], options: [:rollback])[:choice]).to eq('rollback')
    end

    it 'can explain why it has no preference' do
      expect(choose(events: [])).to include(status: :abstained, choice: nil, confidence: 0.0, reason: :no_evidence, evidence_ids: [])
      expect(choose(events: [rated(id: '1')])).to include(status: :abstained, choice: nil, reason: :insufficient_support)
    end

    it 'refuses unsupported options, tasks, self-comparisons, mixed forms and untraceable events' do
      events = [
        comparison(id: 1, winner: :unavailable), comparison(id: 2, loser: :unavailable),
        comparison(id: 3, winner: :rollback, loser: :rollback), comparison(id: 4, outcome: :accepted),
        comparison(id: 5, task: 'code_review'), rated(id: 6, action: :unavailable), rated(id: 7, task: nil),
        rated(id: ' '), rated(id: nil), rated(id: []), rated(id: 8, 'id' => 9), nil, :bad
      ]
      expect(choose(events: events)).to include(reason: :no_evidence, evidence_ids: [])
      expect(choose(events: [], options: [])[:reason]).to eq(:invalid_options)
      expect(choose(events: [], options: ['untrusted sentence'])[:reason]).to eq(:invalid_options)
      expect(choose(events: [], task: nil)[:reason]).to eq(:invalid_task)
      expect(choose(events: nil)[:reason]).to eq(:invalid_evidence)
    end

    it 'does not treat a delivery, technical success, traffic or silence as a vote or decay clock' do
      events = [rated(id: 'a'), rated(id: 'b')]
      ignored = %i[delivered completed success failure observed pending neutral].map { |kind| rated(id: kind, outcome: kind) }
      ignored.push(rated(id: 'x', source: :tool), comparison(id: 'y', source: :system), rated(id: 'z', outcome: nil))
      expect(choose(events: events + (ignored * 100))).to eq(choose(events: events))
    end

    it 'counts every receipt at most once, even after a conflicting replay' do
      event = comparison(id: 'first')
      duplicate = comparison(id: 'first', winner: :compatibility, loser: :rollback)
      expect(choose(events: [event, duplicate] * 50)).to eq(choose(events: [event]))
    end

    it 'removes superseded judgments even when an old receipt returns later' do
      first = comparison(id: 'before')
      corrected = comparison(id: 'after', winner: :compatibility, loser: :rollback, supersedes: 'before')
      stale = rated(id: 'late', supersedes: 'before')
      result = choose(events: [first, corrected, stale, first, rated(id: 'other', action: :compatibility)])
      expect(result).to include(choice: 'compatibility', evidence_ids: %w[after other])
      expect(result[:ranked].first).to include(wins: 2, losses: 0)
    end

    it 'does not let an unrelated correction rewrite another task' do
      events = [rated(id: 'a'), rated(id: 'b')]
      incoming = [rated(id: 'c', task: :deployment, supersedes: 'b'), rated(id: 'd', supersedes: 'missing')]
      expect(choose(events: events + incoming)).to eq(choose(events: events))
    end

    it 'requires an exact agent and principal match if ownership is supplied' do
      own = [rated(id: 'one', agent_id: 'agent-1', identity: 'reader-1'), rated(id: 'two', agent_id: 'agent-1', identity: 'reader-1')]
      others = [rated(id: 'three', agent_id: 'agent-1', identity: 'reader-2'), rated(id: 'four', agent_id: 'agent-2', identity: 'reader-1'), rated(id: 'five')]
      expect(choose(events: own + others, agent_id: 'agent-1', identity: 'reader-1')).to include(choice: 'rollback', evidence_ids: %w[one two])
      expect(choose(events: others, agent_id: 'agent-1', identity: 'reader-1')[:choice]).to be_nil
      expect(choose(events: own)[:reason]).to eq(:no_evidence)
      expect(choose(events: [], identity: 'reader-1')[:reason]).to eq(:invalid_scope)
      expect(choose(events: [], agent_id: 'agent-1', identity: '')[:reason]).to eq(:invalid_scope)
    end

    it 'requires fresh endorsement after explicit rejection and never infers an opposite from a veto' do
      prior = Array.new(8) { |i| rated(id: i) }
      rejected = rated(id: 'r', outcome: 'rejected')
      expect(choose(events: prior)[:choice]).to eq('rollback')
      expect(choose(events: prior + [rejected])[:choice]).to be_nil
      expect(choose(events: prior + [rejected, rated(id: 'new')])[:choice]).to be_nil
      expect(choose(events: prior + [rejected, rated(id: 'new'), rated(id: 'another')])[:choice]).to eq('rollback')
      expect(choose(events: [rejected, rated(id: 'r2', outcome: 'rejected')])[:choice]).to be_nil
    end

    it 'abstains on balanced contradictory evidence independent of option ordering' do
      events = 3.times.flat_map do |id|
        [comparison(id: "a-#{id}"), comparison(id: "b-#{id}", winner: :compatibility, loser: :rollback)]
      end
      expect(choose(events: events)).to include(status: :abstained, choice: nil, reason: :uncertain)
      expect(choose(events: events, options: options.reverse)).to eq(choose(events: events))
    end

    it 'reverses a long-established habit on recent independent comparisons' do
      prior = Array.new(40) { |id| comparison(id: "old-#{id}") }
      recent = Array.new(4) { |id| comparison(id: "new-#{id}", winner: :compatibility, loser: :rollback) }
      expect(choose(events: prior)[:choice]).to eq('rollback')
      result = choose(events: prior + recent + prior)
      expect(result[:choice]).to eq('compatibility')
      expect(result[:evidence_ids].length).to eq(32)
      expect(result[:evidence_ids].last(4)).to eq(%w[new-0 new-1 new-2 new-3])
    end

    it 'rebuilds the same decision from persisted evidence without holding any learner state' do
      events = [comparison(id: 'a'), rated(id: 'b')].each(&:freeze).freeze
      first = choose(events: events)
      restored = Legion::JSON.load(Legion::JSON.dump(events))
      expect(choose(events: restored)).to eq(first)
      expect(choose(events: restored.map { |event| event.transform_keys(&:to_s) })).to eq(first)
      expect(choose(events: [])[:choice]).to be_nil
    end

    it 'learns independently for each task when the same receipt labels appear in multiple contexts' do
      release = [rated(id: 'a'), rated(id: 'b')]
      investigation = release.map { |event| event.merge(task: 'investigation', action: 'verification') }
      events = release + investigation
      expect(choose(events: events)[:choice]).to eq('rollback')
      expect(choose(events: events, task: 'investigation')[:choice]).to eq('verification')
      expect(choose(events: events, task: 'unknown')[:choice]).to be_nil
    end

    it 'allows a newer correction to reverse an earlier correction on fresh evidence' do
      original = rated(id: 'event')
      correction = rated(id: 'second', action: 'compatibility', supersedes: 'event')
      latest = rated(id: 'third', action: 'verification', supersedes: 'second')
      result = choose(events: [original, correction, latest, rated(id: 'fourth', action: 'verification')])
      expect(result).to include(choice: 'verification', evidence_ids: %w[third fourth])
      expect(result[:ranked].drop(1)).to all(include(score: 0.5, evidence_ids: []))
    end
  end
end
