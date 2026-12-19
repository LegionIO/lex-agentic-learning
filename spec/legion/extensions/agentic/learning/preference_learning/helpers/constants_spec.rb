# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants do
  describe 'PREFERENCE_LABELS' do
    subject(:labels) { described_class::PREFERENCE_LABELS }

    it 'labels 0.9 as strongly_preferred' do
      label = labels.find { |range, _| range.cover?(0.9) }&.last
      expect(label).to eq(:strongly_preferred)
    end

    it 'labels 0.7 as preferred' do
      label = labels.find { |range, _| range.cover?(0.7) }&.last
      expect(label).to eq(:preferred)
    end

    it 'labels 0.5 as neutral' do
      label = labels.find { |range, _| range.cover?(0.5) }&.last
      expect(label).to eq(:neutral)
    end

    it 'labels 0.3 as disliked' do
      label = labels.find { |range, _| range.cover?(0.3) }&.last
      expect(label).to eq(:disliked)
    end

    it 'labels 0.1 as strongly_disliked' do
      label = labels.find { |range, _| range.cover?(0.1) }&.last
      expect(label).to eq(:strongly_disliked)
    end
  end

  describe 'numeric constants' do
    it 'defines MAX_OPTIONS' do
      expect(described_class::MAX_OPTIONS).to eq(200)
    end

    it 'defines MAX_COMPARISONS' do
      expect(described_class::MAX_COMPARISONS).to eq(1000)
    end

    it 'defines MAX_HISTORY' do
      expect(described_class::MAX_HISTORY).to eq(500)
    end
  end
end
