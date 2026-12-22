# frozen_string_literal: true

require 'legion/extensions/agentic/learning/preference_learning/actors/decay'

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Actor::Decay do
  subject(:actor) { described_class.allocate }

  it 'reads the configured interval at scheduling time and dispatches to the local preference runner' do
    expect(actor.time).to eq(300)
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { decay_interval: 1.5 } } } }) do
      expect(actor.time).to eq(1.5)
    end
    expect(actor.time).to eq(300)
    expect(actor.use_runner?).to be(false)
    expect(actor.check_subtask?).to be(false)
    expect(actor.runner_class).to eq(Legion::Extensions::Agentic::Learning::PreferenceLearning::Runners::PreferenceLearning)
    expect(actor.runner_function).to eq('update_preference_learning')
    expect(actor.runner_class.public_send(actor.runner_function)).to include(decayed: be_an(Integer))
  end

  it 'rejects a zero or invalid timer duration' do
    [0, -1, '10', false, nil, Float::NAN, Float::INFINITY].each do |interval|
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { decay_interval: interval } } } }) do
        expect { actor.time }.to raise_error(ArgumentError, /decay_interval/)
      end
    end
  end
end
