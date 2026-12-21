# frozen_string_literal: true

require 'legion/extensions/agentic/learning/preference_learning/helpers/scoring'

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Scoring do
  include_context 'isolated learning settings'

  let(:configured) { learning[:preference_learning] }
  let(:engine) { Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::PreferenceEngine.new }

  it 'uses the declared defaults when the host has not yet discovered the extension' do
    expect(Legion::Settings.get.merged_modules[:extensions][:agentic][:learning][:preference_learning]).to eq(
      max_options: 200, report_limit: 5, comparison_limit: 10, stability_threshold: 0.1, decay_interval: 300,
      decay_rate: 0.01, decision_decay: 0.25, strategy_window: 32, min_wins: 2, min_margin: 0.08, default_preference: 0.5,
      preference_floor: 0.0, preference_ceiling: 1.0, win_boost: 0.08, loss_penalty: 0.06,
      label_thresholds: { disliked: 0.2, neutral: 0.4, preferred: 0.6, strongly_preferred: 0.8 }
    )
  end

  it 'validates integer counts separately from score fractions and preserves partial overrides' do
    overrides = { strategy_window: 12, min_wins: 4 }
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: overrides } } }) do
      snapshot = Legion::Extensions::Agentic::Learning.settings[:preference_learning]
      expect { described_class.validate!(values: snapshot) }.not_to raise_error
      expect(snapshot).to include(strategy_window: 12, min_wins: 4, min_margin: 0.08)
      expect(overrides).to eq(strategy_window: 12, min_wins: 4)
    end
    configured.merge!(strategy_window: 2, min_wins: 2, min_margin: 0.1)
    expect { described_class.validate!(values: configured) }.not_to raise_error
    expect(overrides).not_to be_frozen
  end

  it 'rejects fractional or unsafe evidence counts and nonpositive or nonfinite margins' do
    {
      max_options:     [-1, 1.5, '200', false, nil],
      strategy_window: [1, 33, 2.0, '8', nil],
      min_wins:        [1, 33, 2.5, '2', nil],
      min_margin:      [0, -0.01, 1.01, Float::INFINITY, Float::NAN, '0.08', nil, false]
    }.each do |field, invalid_values|
      invalid_values.each do |value|
        expect { described_class.validate!(values: configured.merge(field => value)) }.to raise_error(ArgumentError, /preference_learning\.#{field}/)
      end
    end
    configured.merge!(strategy_window: 3, min_wins: 4)
    expect { described_class.validate!(values: configured) }.to raise_error(ArgumentError, /min_wins/)
  end

  it 'applies partial overrides to new options, feedback, clamping and decay without changing the caller settings' do
    configured.merge!(default_preference: 0.25, preference_floor: 0.1, preference_ceiling: 0.55,
                      win_boost: 0.2, loss_penalty: 0.1, decay_rate: 0.5)
    previous = configured.dup
    a = engine.register_option(label: 'a')
    b = engine.register_option(label: 'b')
    expect(a).to include(preference_score: 0.25, preference_label: :neutral)
    expect(engine.record_comparison(winner_id: a[:id], loser_id: b[:id])).to include(
      winner_score: be_within(0.00001).of(0.45), loser_score: be_within(0.00001).of(0.15)
    )
    expect(engine.record_feedback(option_id: a[:id], outcome: :accepted)).to include(score: 0.55)
    expect(engine.record_feedback(option_id: b[:id], outcome: :rejected)).to include(score: 0.1)
    expect(engine.to_h[:options].map { |option| option[:preference_label] }).to eq(%i[strongly_preferred strongly_disliked])
    engine.decay_all
    expect(engine.top_preferences.first[:preference_score]).to be_within(0.00001).of(0.4)
    expect(engine.bottom_preferences.first[:preference_score]).to be_within(0.00001).of(0.175)
    expect(configured).to eq(previous)
    expect(configured).not_to be_frozen
  end

  it 'reads changes on an existing engine and gives explicit decay precedence, including zero' do
    id = engine.register_option(label: 'a').fetch(:id)
    before = engine.record_feedback(option_id: id, outcome: :accepted).fetch(:score)
    configured[:decay_rate] = 1.0
    engine.decay_all(rate: 0)
    expect(engine.top_preferences.first[:preference_score]).to eq(before)
    engine.decay_all
    expect(engine.top_preferences.first[:preference_score]).to eq(0.5)
  end

  it 'rejects invalid settings before changing counts or scores' do
    a = engine.register_option(label: 'a')
    b = engine.register_option(label: 'b')
    before = engine.to_h
    original = configured
    [nil, false, { decay_rate: '0.4' }, { decision_decay: Float::INFINITY }, { preference_floor: -1 },
     { preference_ceiling: 1.1 }, { preference_floor: 0.6 }, { default_preference: 1.0 },
     { win_boost: Float::NAN }, { loss_penalty: -0.2 }].each do |invalid|
      learning[:preference_learning] = invalid.is_a?(Hash) ? original.merge(invalid) : invalid
      expect { engine.decay_all }.to raise_error(ArgumentError)
      expect { engine.record_comparison(winner_id: a[:id], loser_id: b[:id]) }.to raise_error(ArgumentError)
    end
    learning[:preference_learning] = original
    expect(engine.to_h).to eq(before)
  end

  it 'does not treat a malformed explicit rate as an omitted override' do
    option = engine.register_option(label: 'a')
    engine.record_feedback(option_id: option[:id], outcome: :accepted)
    before = engine.to_h
    [nil, '0.5', -1.0, Float::NAN, Float::INFINITY].each do |rate|
      expect { engine.decay_all(rate: rate) }.to raise_error(ArgumentError)
    end
    expect(engine.to_h).to eq(before)
  end
end
