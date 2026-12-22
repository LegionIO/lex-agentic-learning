# frozen_string_literal: true

require 'legion/extensions/agentic/learning/outcome_listener/helpers/initiative_attempts'

RSpec.describe Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::InitiativeAttempts, '.replay' do
  let(:owner) { { agent_id: 'one', identity: digest(value: 'reader'), generation: digest(value: 'project') } }
  let(:scope) { digest(value: Legion::JSON.dump(owner.values)) }
  let(:attempt) do
    { id: digest(value: 'first'), scope: scope, kind: 'attempt', need_id: digest(value: 'need'),
      domain: 'research', focus: 'sources', approach: 'comparison' }
  end
  let(:check) { { id: digest(value: 'check'), scope: scope, kind: 'check', source: 'verified', attempt_id: attempt[:id], success: true } }
  let(:benefit) { { id: digest(value: 'report'), scope: scope, kind: 'benefit', source: 'human', attempt_id: attempt[:id], success: true } }

  def digest(value:, **)
    Digest::SHA256.hexdigest(value)
  end

  def replay(rows:, **)
    described_class.replay(scope: scope, history: rows, agent_id: owner[:agent_id],
                           identity: owner[:identity], generation: owner[:generation], **)
  end

  it 'projects typed decisions and their exact supporting IDs without any original content' do
    rows = [attempt.merge(content: 'draft text'), check, benefit.merge(content: 'private reply')]
    expected = { domain: 'research', focus: 'sources', approach: 'comparison', need_id: attempt[:need_id],
                 check: { id: check[:id], success: true, order: 1 }, benefit: { id: benefit[:id], success: true, order: 2 } }
    expect(replay(rows: rows)).to eq([expected])
    expect(Legion::JSON.load(Legion::JSON.dump(replay(rows: rows)))).to eq([expected])
    expect(replay(rows: Legion::JSON.load(Legion::JSON.dump(rows)))).to eq([expected])
    expect(replay(rows: [])).to be_empty
  end

  it 'never treats delivery, a successful check or unsupported praise as evidence of benefit' do
    delivered = benefit.merge(kind: 'delivery', id: digest(value: 'returned'))
    expect(replay(rows: [attempt, delivered, check]).first.keys).not_to include(:benefit)
    expect(replay(rows: [attempt, benefit]).first.keys).not_to include(:benefit)
    expect(replay(rows: [attempt, check.merge(success: false), benefit]).first.keys).not_to include(:benefit)
    expect(replay(rows: [attempt, benefit, check, benefit]).first.keys).not_to include(:benefit)
  end

  it 'requires an earlier attempt and an independent verified receipt' do
    expect(replay(rows: [check, attempt, check, benefit]).first.keys).not_to include(:check, :benefit)
    [check.merge(source: 'human'), check.merge(verified: false), check.merge(success: 'true'),
     check.merge(generated: true), check.merge(internal: true)].each do |invalid|
      expect(replay(rows: [attempt, invalid, benefit])).to eq(replay(rows: [attempt]))
    end
  end

  it 'ignores cross-scope and unrelated grades' do
    variants = [
      { attempt_id: digest(value: 'unrelated') }, { id: 'bad' }, { scope: digest(value: 'elsewhere') },
      { approach: 'other' }, { need_id: digest(value: 'other need') }, { domain: 'debugging' }, { focus: 'other' },
      { identity: digest(value: 'other reader') }, { generation: digest(value: 'other project') }, { agent_id: 'two' },
      { temporary: true }, { withdrawn: true }, { success: 1 }, { replayed: true }, { generated: true },
      { internal: true }, { quoted: true }, { forwarded: true }, { source: 'system' }
    ]
    variants.each { |fields| expect(replay(rows: [attempt, check, benefit.merge(fields)])).to eq(replay(rows: [attempt, check])) }
  end

  it 'keeps each replay independent across interleaved owners and reused receipt IDs' do
    other = owner.merge(agent_id: 'two')
    other_scope = digest(value: Legion::JSON.dump(other.values))
    events = [attempt, check, benefit].map(&:freeze).freeze
    other_events = events.map { |row| row.merge(scope: other_scope).freeze }.freeze
    mixed = events.zip(other_events).flatten
    other_trial = described_class.replay(scope: other_scope, history: mixed, **other).fetch(0)
    expect(other_trial.fetch(:check)).to include(id: check[:id], order: 3)
    expect(other_trial.fetch(:benefit)).to include(id: benefit[:id], order: 5)
    expect(replay(rows: other_events)).to be_empty
    expect(replay(rows: events.drop(1))).to be_empty
    trial = replay(rows: mixed).fetch(0)
    expect(trial.fetch(:check)).to include(id: check[:id], order: 2)
    expect(trial.fetch(:benefit)).to include(id: benefit[:id], order: 4)
  end

  it 'replaces changed human judgments once while retaining the technical result' do
    correction = benefit.merge(id: digest(value: 'correction'), success: false)
    trial = replay(rows: [attempt, check, benefit, correction, attempt, benefit, correction]).first
    expect(trial[:benefit]).to eq(id: correction[:id], success: false, order: 3)
    expect(trial[:check]).to include(id: check[:id], success: true)
  end

  it 'withdraws benefit after a failed re-check and never revives a stale vote on recovery' do
    failure = check.merge(id: digest(value: 'regression'), success: false)
    recovery = check.merge(id: digest(value: 'recovery'))
    rows = [attempt, check, benefit, failure]
    expect(replay(rows: rows).first[:check]).to include(success: false, id: failure[:id])
    expect(replay(rows: rows + [recovery, benefit]).first.keys).not_to include(:benefit)
    expect(replay(rows: rows + [recovery, benefit.merge(id: digest(value: 'new'))]).first[:benefit]).to include(success: true)
  end

  it 'rejects malformed ownership, labels, cross-project snapshots and unbounded histories' do
    expect(replay(rows: [attempt], generation: digest(value: 'elsewhere'))).to be_empty
    expect(replay(rows: [attempt], agent_id: 'other')).to be_empty
    expect(replay(rows: [attempt], scope: 'invalid')).to be_empty
    expect(replay(rows: [attempt.merge(approach: 'send it now')])).to be_empty
    expect(replay(rows: [attempt.merge(quoted: true), check, benefit])).to be_empty
    expect(replay(rows: [nil, {}, attempt.merge(need_id: nil)])).to be_empty
    expect(replay(rows: [attempt] * 129)).to be_empty
  end

  it 'admits a larger configured history without counting duplicate receipts or discarding the original check' do
    rows = ([attempt, check] + Array.new(297, attempt) + [benefit]).each(&:freeze).freeze
    expect(replay(rows: rows)).to be_empty
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { initiative_attempts: { report_limit: 300 } } } }) do
      report = replay(rows: rows)
      expect(report).to contain_exactly(include(check: include(id: check[:id], order: 1), benefit: include(id: benefit[:id], order: 299)))
      expect(replay(rows: rows)).to eq(report)
    end
    expect(replay(rows: rows)).to be_empty
  end

  it 'rejects a batch beyond the configured budget before testing its receipts' do
    expect(described_class).not_to receive(:scoped?)
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { initiative_attempts: { report_limit: 300 } } } }) do
      expect(replay(rows: Array.new(301, attempt))).to be_empty
    end
  end

  describe 'report retention' do
    include_context 'isolated learning settings'

    let(:initiative) { learning[:initiative_attempts] }

    before { initiative[:report_limit] = 1 }

    it 'allows a shorter raw batch separately from retained report count' do
      initiative[:input_limit] = 3
      expect(replay(rows: [attempt, check, benefit]).first[:benefit]).to include(success: true)
      expect(replay(rows: [attempt, check, benefit, check])).to be_empty
      initiative[:input_limit] = 0
      expect { replay(rows: [attempt]) }.to raise_error(ArgumentError, /initiative_attempts\.input_limit/)
    end

    it 'keeps attempt IDs, checks and the latest judgment per topic and approach' do
      rows = [attempt, check, benefit]
      [%w[sources comparison], %w[notes comparison], %w[sources question]].each_with_index do |(focus, approach), index|
        key = digest(value: "attempt-#{index}")
        rows << attempt.merge(id: key, need_id: digest(value: "need-#{index}"), focus: focus, approach: approach)
        rows << check.merge(id: digest(value: "check-#{index}"), attempt_id: key)
        rows << benefit.merge(id: digest(value: "report-#{index}"), attempt_id: key, success: index.positive?)
      end
      result = replay(rows: rows.freeze)
      expect(result.size).to eq(4)
      expect(result.first).to include(need_id: attempt[:need_id], check: include(success: true))
      expect(result.first).not_to have_key(:benefit)
      expect(result.drop(1).map { |entry| entry[:benefit][:success] }).to eq([false, true, true])
      initiative[:report_limit] = 2
      expect(replay(rows: rows).first[:benefit]).to include(id: benefit[:id], success: true)
      expect(replay(rows: rows + [benefit]).first[:benefit][:order]).to eq(2)
    end

    it 'retains the newest attempt answer independently of a late correction and never replays the original' do
      second = attempt.merge(id: digest(value: 'second'), need_id: digest(value: 'other need'))
      verified = check.merge(id: digest(value: 'verified'), attempt_id: second[:id])
      answered = benefit.merge(id: digest(value: 'answered'), attempt_id: second[:id])
      correction = benefit.merge(id: digest(value: 'correction'), success: false)
      rows = [attempt, check, benefit, second, verified, answered, correction, benefit]
      result = replay(rows: rows)
      expect(result.first[:benefit]).to include(id: correction[:id], success: false, order: 6)
      expect(result.last[:benefit]).to include(id: answered[:id], success: true, order: 5)
    end

    it 'rejects invalid report limits' do
      [0, -1, '129', 2.5, false, nil].each do |value|
        initiative[:report_limit] = value
        expect { replay(rows: []) }.to raise_error(ArgumentError, /initiative_attempts\.report_limit/)
      end
    end
  end
end
