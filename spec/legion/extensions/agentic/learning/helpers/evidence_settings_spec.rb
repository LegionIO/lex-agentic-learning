# frozen_string_literal: true

require 'legion/extensions/agentic/learning/helpers/evidence_settings'

RSpec.describe Legion::Extensions::Agentic::Learning::Helpers::EvidenceSettings do
  let(:configured) { {} }

  before do
    allow(Legion::Settings).to receive(:[]).and_call_original
    allow(Legion::Settings).to receive(:[]).with(:extensions).and_return({ agentic: { learning: configured } })
  end

  it 'retains previous defaults on a standalone load' do
    expect(described_class.forecast).to eq(max_episodes: 256, min_support: 3, input_limit: 256)
    expect(described_class.initiative_attempts).to eq(report_limit: 128, input_limit: 128)
    expect(described_class.outcome_listener[:outcome_listener]).to eq(
      history_limit: 1000, default_difficulty: 0.5, success_confidence: 0.7, failure_confidence: 0.5
    )
    expect(configured).to be_empty
  end

  it 'derives each input budget from the declared default and the live working window' do
    configured.merge!(forecast: { max_episodes: 300 }, initiative_attempts: { report_limit: 5 })
    original = described_class.forecast
    expect(original).to eq(max_episodes: 300, min_support: 3, input_limit: 300)
    expect(described_class.initiative_attempts).to eq(report_limit: 5, input_limit: 128)
    configured.merge!(forecast: { max_episodes: 3 }, initiative_attempts: { report_limit: 300 })
    expect(described_class.forecast).to eq(max_episodes: 3, min_support: 3, input_limit: 256)
    expect(described_class.initiative_attempts).to eq(report_limit: 300, input_limit: 300)
    expect(original).to be_frozen
    expect(original[:input_limit]).to eq(300)
    expect(configured).to eq(forecast: { max_episodes: 3 }, initiative_attempts: { report_limit: 300 })
  end

  it 'rejects malformed sections without using a different policy for that component' do
    configured.merge!(forecast: false, outcome_listener: nil, initiative_attempts: '1')
    expect { described_class.forecast }.to raise_error(ArgumentError, /forecast/)
    expect { described_class.initiative_attempts }.to raise_error(ArgumentError, /initiative_attempts/)
    expect { described_class.outcome_listener }.to raise_error(ArgumentError, /outcome_listener/)
  end

  it 'takes a fresh immutable snapshot without freezing or populating caller settings' do
    configured[:outcome_listener] = { default_difficulty: 0 }
    previous = described_class.outcome_listener
    configured[:outcome_listener][:default_difficulty] = 1
    expect(previous[:outcome_listener]).to be_frozen
    expect(previous[:outcome_listener][:default_difficulty]).to eq(0)
    expect(described_class.outcome_listener[:outcome_listener][:default_difficulty]).to eq(1)
    expect(configured).to eq(outcome_listener: { default_difficulty: 1 })
  end
end
