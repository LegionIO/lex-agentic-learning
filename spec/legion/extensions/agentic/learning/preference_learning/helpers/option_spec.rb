# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::PreferenceLearning::Helpers::Option do
  subject(:option) { described_class.new(label: 'Option A', domain: :taste) }

  describe '#initialize' do
    it 'assigns a uuid id' do
      expect(option.id).to match(/\A[0-9a-f-]{36}\z/)
    end

    it 'sets label and domain' do
      expect(option.label).to eq('Option A')
      expect(option.domain).to eq(:taste)
    end

    it 'starts with default preference score' do
      expect(option.preference_score).to eq(0.5)
    end

    it 'starts with zero wins and losses' do
      expect(option.wins).to eq(0)
      expect(option.losses).to eq(0)
      expect(option.times_seen).to eq(0)
    end

    it 'records created_at' do
      expect(option.created_at).to be_a(Time)
    end
  end

  describe '#win!' do
    it 'increments wins and times_seen' do
      option.win!
      expect(option.wins).to eq(1)
      expect(option.times_seen).to eq(1)
    end

    it 'increases preference score' do
      before = option.preference_score
      option.win!
      expect(option.preference_score).to be > before
    end

    it 'does not exceed ceiling' do
      20.times { option.win! }
      expect(option.preference_score).to be <= 1.0
    end
  end

  describe '#lose!' do
    it 'increments losses and times_seen' do
      option.lose!
      expect(option.losses).to eq(1)
      expect(option.times_seen).to eq(1)
    end

    it 'decreases preference score' do
      before = option.preference_score
      option.lose!
      expect(option.preference_score).to be < before
    end

    it 'does not go below floor' do
      20.times { option.lose! }
      expect(option.preference_score).to be >= 0.0
    end
  end

  describe '#win_rate' do
    it 'returns 0.0 when no comparisons' do
      expect(option.win_rate).to eq(0.0)
    end

    it 'returns a value between 0 and 1 after comparisons' do
      option.win!
      option.lose!
      expect(option.win_rate).to be_between(0.0, 1.0)
    end
  end

  describe '#preference_label' do
    it 'classifies the original five score levels and includes the lower boundary of each label' do
      { 0.1 => :strongly_disliked, 0.2 => :disliked, 0.3 => :disliked, 0.4 => :neutral, 0.5 => :neutral,
        0.6 => :preferred, 0.7 => :preferred, 0.8 => :strongly_preferred, 0.9 => :strongly_preferred }.each do |score, label|
        option.preference_score = score
        expect(option.preference_label).to eq(label)
      end
    end

    it 'applies a partial label threshold change to an existing score without changing the score itself' do
      option.preference_score = 0.7
      changes = { label_thresholds: { preferred: 0.75 } }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: changes } } }) do
        expect(option.to_h).to include(preference_label: :neutral, preference_score: 0.7)
      end
      expect(option.to_h).to include(preference_label: :preferred, preference_score: 0.7)
    end

    it 'rejects missing, unordered or nonfinite thresholds before a score changes' do
      before = option.to_h
      [nil, { disliked: false }, { neutral: 0.6 }, { preferred: 0.5 }, { strongly_preferred: Float::NAN }].each do |thresholds|
        changes = { label_thresholds: thresholds }
        Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: changes } } }) do
          expect { option.win! }.to raise_error(ArgumentError, /label_thresholds/)
        end
      end
      expect(option.to_h).to eq(before)
    end

    it 'returns :neutral for default score' do
      expect(option.preference_label).to eq(:neutral)
    end

    it 'returns :strongly_preferred after many wins' do
      15.times { option.win! }
      expect(option.preference_label).to eq(:strongly_preferred)
    end

    it 'returns :strongly_disliked after many losses' do
      15.times { option.lose! }
      expect(option.preference_label).to eq(:strongly_disliked)
    end
  end

  describe '#to_h' do
    it 'includes all expected keys' do
      h = option.to_h
      expect(h.keys).to include(:id, :label, :domain, :preference_score, :wins, :losses,
                                :times_seen, :win_rate, :preference_label, :created_at)
    end
  end

  it 'validates each update before mutating any count or score' do
    before = option.to_h
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { win_boost: nil } } } }) do
      expect { option.win!(request_id: 1) }.to raise_error(ArgumentError, /win_boost/)
    end
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: { loss_penalty: Float::NAN } } } }) do
      expect { option.lose! }.to raise_error(ArgumentError, /loss_penalty/)
    end
    expect(option.to_h).to eq(before)
    option.win!(request_id: 2)
    expect(option.to_h).to include(wins: 1, times_seen: 1)
  end

  it 'rejects malformed or missing preference scores' do
    original = option.to_h
    [nil, false].each do |value|
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { preference_learning: value } } }) do
        expect { option.win! }.to raise_error(ArgumentError, /preference_learning/)
        expect { option.lose! }.to raise_error(ArgumentError, /preference_learning/)
      end
    end
    expect(option.to_h).to eq(original)
  end
end
