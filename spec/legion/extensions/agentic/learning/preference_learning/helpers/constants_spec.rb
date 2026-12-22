# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Constants do
  it 'retains an ordered, immutable vocabulary for the five preference levels' do
    expect(described_class::PREFERENCE_LABELS).to eq(%i[strongly_disliked disliked neutral preferred strongly_preferred])
    expect(described_class::PREFERENCE_LABELS).to be_frozen
  end
end
