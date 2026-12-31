# frozen_string_literal: true

require 'legion/extensions/agentic/learning/curiosity/actors/decay'
require 'legion/extensions/agentic/learning/epistemic_curiosity/actors/decay'
require 'legion/extensions/agentic/learning/habit/actors/decay'
require 'legion/extensions/agentic/learning/hebbian/actors/decay'

RSpec.describe Legion::Extensions::Agentic::Learning, 'actor intervals' do
  [
    [Legion::Extensions::Agentic::Learning::Curiosity::Actor::Decay, :curiosity, :decay_interval, 300],
    [Legion::Extensions::Agentic::Learning::EpistemicCuriosity::Actor::Decay, :epistemic_curiosity, :decay_interval, 300],
    [Legion::Extensions::Agentic::Learning::Habit::Actor::Decay, :habit, :decay_interval, 300],
    [Legion::Extensions::Agentic::Learning::Hebbian::Actor::Decay, :hebbian, :decay_interval, 60]
  ].each do |actor, section, key, seconds|
    it "uses #{section}.#{key} at timer startup and preserves its original default" do
      target = actor.allocate
      expect(target.time).to eq(seconds)
      settings = { agentic: { learning: { section => { key => 17.5 } } } }
      Legion::Settings.with_overlay(extensions: settings) { expect(target.time).to eq(17.5) }
      expect(target.time).to eq(seconds)
    end

    it "rejects an invalid #{section}.#{key} before scheduling work" do
      [0, -1, nil, false, '30', Float::NAN, Float::INFINITY].each do |value|
        settings = { agentic: { learning: { section => { key => value } } } }
        Legion::Settings.with_overlay(extensions: settings) do
          expect { actor.allocate.time }.to raise_error(ArgumentError, /#{section}\.#{key}/)
        end
      end
    end
  end
end
