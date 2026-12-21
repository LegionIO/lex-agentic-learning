# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::PreferenceEngine do
  subject(:engine) { described_class.new }

  let(:opt_a_id) { engine.register_option(label: 'Apple', domain: :food)[:id] }
  let(:opt_b_id) { engine.register_option(label: 'Banana', domain: :food)[:id] }

  describe '#register_option' do
    it 'enforces the current capacity before admission and keeps existing options after a decrease to zero' do
      first = engine.register_option(label: 'first')
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { max_options: 0 } } } }) do
        expect(engine.register_option(label: 'second', max_options: 2)).to eq(error: 'max options reached')
        expect(engine.top_preferences).to eq([first])
        expect(engine.record_feedback(option_id: first[:id], outcome: :accepted)[:score]).to be > first[:preference_score]
      end
      expect(engine.register_option(label: 'second')).to include(label: 'second')
      expect(engine.to_h[:total_options]).to eq(2)
    end

    it 'honors a raised limit without changing the default for subsequent operations' do
      200.times { |index| engine.register_option(label: index.to_s) }
      expect(engine.register_option(label: 'next')).to eq(error: 'max options reached')
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { max_options: 201 } } } }) do
        expect(engine.register_option(label: 'next')).to include(label: 'next')
        expect(engine.register_option(label: 'last')).to eq(error: 'max options reached')
      end
      expect(engine.to_h[:total_options]).to eq(201)
    end

    it 'rejects malformed capacity before registration' do
      [-1, '1', nil, false, 1.5].each do |limit|
        Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { max_options: limit } } } }) do
          expect { engine.register_option(label: 'invalid') }.to raise_error(ArgumentError, /max_options/)
        end
      end
      expect(engine.to_h[:total_options]).to eq(0)
    end

    it 'returns a hash with id, label, domain' do
      result = engine.register_option(label: 'Cherry', domain: :food)
      expect(result[:id]).to match(/\A[0-9a-f-]{36}\z/)
      expect(result[:label]).to eq('Cherry')
      expect(result[:domain]).to eq(:food)
    end

    it 'starts with default preference score' do
      result = engine.register_option(label: 'Date')
      expect(result[:preference_score]).to eq(0.5)
    end
  end

  describe '#record_comparison' do
    it 'increases winner score and decreases loser score' do
      engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id)
      top = engine.top_preferences(domain: :food, limit: 1)
      expect(top.first[:id]).to eq(opt_a_id)
    end

    it 'returns comparison summary' do
      result = engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id)
      expect(result[:comparisons]).to eq(1)
      expect(result[:winner_score]).to be > 0.5
      expect(result[:loser_score]).to be < 0.5
    end

    it 'returns error for unknown option' do
      result = engine.record_comparison(winner_id: 'bad-id', loser_id: opt_b_id)
      expect(result[:error]).to eq('option not found')
    end
  end

  describe '#record_feedback' do
    it 'updates a single option without registering a pairwise comparison' do
      other = opt_b_id
      accepted = engine.record_feedback(option_id: opt_a_id, outcome: :accepted)
      expect(accepted[:score]).to be > 0.5
      expect(engine.record_feedback(option_id: opt_a_id, outcome: :rejected)[:score]).to be < accepted[:score]
      expect(engine.to_h[:comparisons]).to eq(0)
      expect(engine.to_h[:options].find { |opt| opt[:id] == other }[:times_seen]).to eq(0)
    end

    it 'rejects an unknown option or outcome without a vote' do
      expect(engine.record_feedback(option_id: 'absent', outcome: :accepted)).to have_key(:error)
      expect(engine.record_feedback(option_id: opt_a_id, outcome: :success)).to have_key(:error)
      expect(engine.to_h[:options].first[:times_seen]).to eq(0)
    end
  end

  describe '#predict_preference' do
    it 'predicts winner after comparisons' do
      3.times { engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id) }
      result = engine.predict_preference(option_a_id: opt_a_id, option_b_id: opt_b_id)
      expect(result[:preferred_id]).to eq(opt_a_id)
    end

    it 'returns confidence as a 0..1 value' do
      engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id)
      result = engine.predict_preference(option_a_id: opt_a_id, option_b_id: opt_b_id)
      expect(result[:confidence]).to be_between(0.0, 1.0)
    end

    it 'returns error for unknown option' do
      result = engine.predict_preference(option_a_id: 'bad-id', option_b_id: opt_b_id)
      expect(result[:error]).to eq('option not found')
    end
  end

  describe '#top_preferences' do
    it 'uses separate report and comparison limits with explicit per-call precedence' do
      12.times { |index| engine.register_option(label: index.to_s) }
      expect(engine.top_preferences.size).to eq(5)
      expect(engine.bottom_preferences.size).to eq(5)
      expect(engine.most_compared.size).to eq(10)
      changes = { report_limit: 0, comparison_limit: 2 }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: changes } } }) do
        expect(engine.top_preferences).to be_empty
        expect(engine.bottom_preferences).to be_empty
        expect(engine.most_compared.size).to eq(2)
        expect(engine.top_preferences(limit: 2).size).to eq(2)
        expect(engine.bottom_preferences(limit: 1).size).to eq(1)
        expect(engine.most_compared(limit: 0)).to be_empty
      end
      expect(engine.top_preferences.size).to eq(5)
      expect(engine.most_compared.size).to eq(10)
    end

    it 'rejects malformed report limits and bounds a large valid count by the number of available items' do
      engine.register_option(label: 'first')
      changes = { report_limit: false, comparison_limit: -1 }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: changes } } }) do
        expect { engine.top_preferences }.to raise_error(ArgumentError, /report_limit/)
        expect { engine.bottom_preferences }.to raise_error(ArgumentError, /report_limit/)
        expect { engine.most_compared }.to raise_error(ArgumentError, /comparison_limit/)
        expect(engine.top_preferences(limit: 2**80).size).to eq(1)
      end
    end

    it 'returns options sorted by score descending' do
      engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id)
      top = engine.top_preferences(domain: :food, limit: 2)
      expect(top.first[:id]).to eq(opt_a_id)
    end

    it 'respects limit' do
      3.times { engine.register_option(label: "opt#{it}") }
      top = engine.top_preferences(limit: 2)
      expect(top.size).to be <= 2
    end

    it 'returns all domains when domain is nil' do
      opt_a_id
      engine.register_option(label: 'X', domain: :color)
      result = engine.top_preferences(domain: nil, limit: 10)
      domains = result.map { |o| o[:domain] }.uniq
      expect(domains).to include(:food, :color)
    end
  end

  describe '#bottom_preferences' do
    it 'returns options sorted by score ascending' do
      engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id)
      bottom = engine.bottom_preferences(domain: :food, limit: 1)
      expect(bottom.first[:id]).to eq(opt_b_id)
    end
  end

  describe '#preferences_by_domain' do
    it 'returns only options for given domain' do
      fresh = described_class.new
      fresh.register_option(label: 'Apple', domain: :food)
      fresh.register_option(label: 'Red', domain: :color)
      result = fresh.preferences_by_domain(domain: :food)
      expect(result.map { |o| o[:domain] }.uniq).to eq([:food])
    end
  end

  describe '#preference_stability' do
    it 'returns 0.0 with fewer than 2 options' do
      engine2 = described_class.new
      engine2.register_option(label: 'Solo')
      expect(engine2.preference_stability).to eq(0.0)
    end

    it 'returns a non-negative float with multiple options' do
      opt_a_id
      opt_b_id
      3.times { engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id) }
      expect(engine.preference_stability).to be >= 0.0
    end
  end

  describe '#most_compared' do
    it 'returns options sorted by times_seen descending' do
      3.times { engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id) }
      result = engine.most_compared(limit: 2)
      expect(result.first[:times_seen]).to be >= result.last[:times_seen]
    end
  end

  describe '#decay_all' do
    it 'checks the decay rate before changing any scores' do
      expect { engine.decay_all(rate: 1.5) }.to raise_error(ArgumentError)
    end

    it 'returns the count of options' do
      opt_a_id
      opt_b_id
      expect(engine.decay_all).to eq(2)
    end

    it 'nudges scores toward default (0.5)' do
      3.times { engine.record_comparison(winner_id: opt_a_id, loser_id: opt_b_id) }
      before_a = engine.top_preferences(domain: :food, limit: 1).first[:preference_score]
      engine.decay_all
      after_a = engine.top_preferences(domain: :food, limit: 1).first[:preference_score]
      expect(after_a).to be < before_a
    end
  end

  describe '#to_h' do
    it 'includes total_options, comparisons, stability, options' do
      opt_a_id
      opt_b_id
      h = engine.to_h
      expect(h[:total_options]).to eq(2)
      expect(h[:comparisons]).to eq(0)
      expect(h[:options]).to be_an(Array)
    end
  end

  describe 'live scoring settings' do
    it 'uses the active overlay without retaining it in a long-lived engine' do
      id = engine.register_option(label: 'first')[:id]
      changes = { win_boost: 0.2 }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: changes } } }) do
        expect(engine.record_feedback(option_id: id, outcome: :accepted)[:score]).to be_within(0.00001).of(0.7)
      end
      expect(engine.record_feedback(option_id: id, outcome: :accepted)[:score]).to be_within(0.00001).of(0.78)
      expect(engine.to_h[:options].first).to include(wins: 2, losses: 0, times_seen: 2)
      expect(changes).to eq(win_boost: 0.2)
      expect(changes).not_to be_frozen
    end

    it 'rejects malformed inputs before registering any options' do
      [false, { win_boost: nil }, { min_wins: 1 }, { loss_penalty: Float::NAN }].each do |value|
        Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: value } } }) do
          expect { engine.register_option(label: 'invalid') }.to raise_error(ArgumentError, /preference_learning/)
        end
      end
      expect(engine.to_h[:total_options]).to eq(0)
    end
  end
end
