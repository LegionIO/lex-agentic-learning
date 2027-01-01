# frozen_string_literal: true

require 'spec_helper'
require 'digest/sha2'
require 'stringio'
require 'legion/apollo/version'
require 'legion/apollo/local'
require 'legion/data/local'
require 'sequel/extensions/migration'
require 'legion/extensions/agentic/learning/outcome_listener/client'

RSpec.describe Legion::Extensions::Agentic::Learning::OutcomeListener::Client, '#technical_outcomes' do
  include_context 'isolated learning settings'

  subject(:client) { described_class.new }

  let(:database) { Sequel.sqlite }
  let(:knowledge) { Legion::Data::Model::Local::Apollo::Knowledge.on(database: database) }
  let(:source) { 'system:task_observer' }
  let(:runner) { 'Legion::Extensions::Garden::Runners::Seeds' }
  let(:receipt) do
    { source_agent: source, runner_class: runner, function: 'grow', status: 'task.failed', message_id: Digest::SHA256.hexdigest('first'),
      task_reference: { task_id: 41, attempt_id: 'attempt-1', scope_sha256: 'a' * 64 } }
  end
  let(:timestamp) { Time.utc(2026, 1, 1) }
  let(:observer) { learning[:outcome_listener] }

  before do
    described_class.reset!
    Legion::Apollo::Local.shutdown
    Sequel::TimestampMigrator.new(database, Legion::Apollo::Local::MIGRATION_PATH, table: :schema_migrations_apollo_local).run
    allow(Legion::Data::Local).to receive_messages(connected?: true, connection: database, register_migrations: nil)
    Legion::Apollo::Local.start
    allow(Time).to receive(:now).and_return(timestamp)
  end

  after do
    Legion::Apollo::Local.shutdown
    database.disconnect
  end

  describe 'publication warning diagnostics' do
    let(:output) { StringIO.new }

    around do |example|
      previous = Legion::Logging.current_settings
      Legion::Logging.setup(level: 'debug', format: :text, async: false, color: false, log_file: File::NULL, log_stdout: false)
      Legion::Logging.log.reopen(output)
      example.run
    ensure
      Legion::Logging.setup(**previous)
    end

    before do
      allow(Legion::Apollo::Local).to receive(:ingest).and_call_original
    end

    [
      [:prepare, { success: false, complete: false, results: [], error: :publication_history_unavailable },
       { publication_stage: :prepare, publication_reason: :publication_history_unavailable, publication_complete: false }],
      [:prepare, { success: true, complete: false, results: [] },
       { publication_stage: :prepare, publication_check: :complete_history, publication_complete: false }],
      [:prepare, { success: true, complete: true, results: [], count: 0, publication_head: nil,
                   publication_receipt: { event_id: 'different', predecessor_event_id: nil } },
       { publication_stage: :receipt_validation, publication_check: :event_task_content }],
      [:write, { success: false, error: :publication_predecessor_mismatch, publication_status: :unresolved },
       { publication_stage: :write, publication_reason: :publication_predecessor_mismatch, publication_status: :unresolved }],
      [:write, { success: true, id: 7, error: 'sensitive owner response' },
       { publication_stage: :write, publication_check: :acknowledgment }]
    ].each_with_index do |(stage, response, expected), index|
      it "renders ordinary fields and only bounded supplied diagnostics through native output for case #{index}" do
        operation = stage == :prepare ? :query_by_tags : :ingest
        allow(Legion::Apollo::Local).to receive(operation).and_return(response)
        result = client.process_outcome(**receipt)
        expect(result).to include(success: true, lesson_status: :unacknowledged)
        warnings = output.string.lines.select { |line| line.include?('Outcome lesson unacknowledged') }
        expect(warnings.size).to eq(1)
        expect(warnings.first).to include("runner=#{runner}", 'function=grow')
        expected.slice(:publication_stage, :publication_reason).each { |key, value| expect(warnings.first).to include("#{key}=#{value}") }
        expect(warnings.first).not_to include('sensitive owner response', 'scope_sha256=', 'event_id=', 'content=')
        expect(warnings.first).not_to include('publication_reason=') unless response[:error].is_a?(Symbol)
        expect(result).not_to have_key(:diagnostics)
        expect(described_class.processed_outcomes.values.first).not_to include(:diagnostics, :publication_reason, :publication_stage)
        expect(Legion::Apollo::Local).not_to have_received(:ingest) if stage == :prepare
      end
    end

    it 'leaves a successful acknowledgment quiet and preserves programming errors' do
      expect(client.process_outcome(**receipt)).to include(success: true, lesson_status: :stored)
      expect(output.string).not_to include('Outcome lesson unacknowledged')
      allow(Legion::Apollo::Local).to receive(:query_by_tags).and_raise(NoMethodError)
      expect { client.process_outcome(**receipt, message_id: Digest::SHA256.hexdigest('programming-error')) }.to raise_error(NoMethodError)
    end
  end

  def corrupt_legacy_history
    original = knowledge.first.except(:id)
    record = Legion::JSON.load(original[:content]).merge(outcome: 'success')
    content = Legion::JSON.dump(record)
    knowledge.insert(original.merge(content: content, content_hash: Digest::SHA256.hexdigest(content)))
  end

  it 'returns only projected execution fields in insertion order after the listener restarts' do
    first = client.process_outcome(**receipt)
    expect(first).to include(success: true, outcome: false, lesson_status: :stored)
    described_class.reset!
    second = Digest::SHA256.hexdigest('second')
    client.process_outcome(**receipt, status: 'task.completed', message_id: second)

    expected = { runner_class: runner, function: 'grow', at: timestamp.to_i, task_reference: receipt[:task_reference] }
    expect(client.technical_outcomes).to eq(
      success: true, invocation_count: 2,
      outcomes: [expected.merge(id: receipt[:message_id], success: false), expected.merge(id: second, success: true)]
    )
    expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener).not_to respond_to(:technical_outcomes)
  end

  it 'reads the same bounded diagnostic and task reference after the listener restarts' do
    reference = { task_id: 42, attempt_id: +'attempt-1', scope_sha256: 'a' * 64 }
    payload = receipt.merge(task_reference: reference, outcome_code: 'validation_failed')
    expect(client.process_outcome(**payload)).to include(success: true, lesson_status: :stored)
    reference[:attempt_id].replace('reused')
    described_class.reset!
    report = client.technical_outcomes
    expect(report[:outcomes]).to contain_exactly(
      id: receipt[:message_id], runner_class: runner, function: 'grow', success: false, at: timestamp.to_i,
      outcome_code: 'validation_failed', task_reference: { task_id: 42, attempt_id: 'attempt-1', scope_sha256: 'a' * 64 }
    )
  end

  it 'preserves the first diagnostic when an unacknowledged delivery is reused before publication' do
    writes = []
    allow(Legion::Apollo::Local).to receive(:ingest) do |**fields|
      writes << Legion::JSON.load(fields.fetch(:content))
      writes.one? ? nil : { success: true, mode: :local, id: 42, publication_status: :accepted }
    end
    reference = { task_id: 42, attempt_id: +'attempt-1', scope_sha256: 'a' * 64 }
    payload = receipt.merge(task_reference: reference, outcome_code: 'validation_failed')
    expect(client.process_outcome(**payload)).to include(lesson_status: :unacknowledged)
    reference[:attempt_id].replace('changed')
    expect(client.process_outcome(**payload, outcome_code: 'generation_failed')).to include(skipped: true, lesson_status: :stored)
    expect(writes.last).to eq(writes.first)
    expect(writes.last).to include(outcome_code:   'validation_failed',
                                   task_reference: { task_id: 42, attempt_id: 'attempt-1', scope_sha256: 'a' * 64 })
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(1)
  end

  it 'never promotes malformed diagnostic envelopes to tracked technical evidence' do
    reference = { task_id: 42, attempt_id: 'attempt-1', scope_sha256: 'a' * 64 }
    invalid = [
      { task_reference: reference.merge(token: 'private diagnostic body') },
      { task_reference: reference.merge(task_id: -1) },
      { task_reference: reference.merge(scope_sha256: 'private diagnostic body') },
      { task_reference: reference, outcome_code: 'private diagnostic body' },
      { task_reference: nil, outcome_code: 'validation_failed' }
    ]
    invalid.each_with_index do |fields, index|
      expect(client.process_outcome(**receipt, **fields,
message_id: Digest::SHA256.hexdigest("invalid-observation-#{index}"))).to include(reason: :invalid_observation)
    end
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    expect(client.technical_outcomes).to include(success: true, invocation_count: 0, outcomes: [])
    expect(knowledge.select_map(:content).join).not_to include('private diagnostic body')
  end

  it 'deduplicates replays across restarts and keeps the first write timestamp' do
    client.process_outcome(**receipt)
    described_class.reset!
    expect(Legion::Apollo::Local).not_to receive(:ingest)
    expect(client.process_outcome(**receipt)).to include(skipped: true, updates: {}, reason: :duplicate_outcome, lesson_status: :deduplicated)
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    rows = knowledge.order(:id).all
    expect(rows.last[:content]).to eq(rows.first[:content])
    expect(rows.size).to eq(1)
    expect(client.technical_outcomes).to include(invocation_count: 1, outcomes: [hash_including(at: timestamp.to_i)])
  end

  it 'keeps an accepted older event superseded after restart without replaying its models or writer' do
    client.process_outcome(**receipt)
    client.process_outcome(**receipt, status: 'task.completed', message_id: Digest::SHA256.hexdigest('recovered'))
    described_class.reset!
    expect(Legion::Apollo::Local).not_to receive(:ingest)
    expect(client.process_outcome(**receipt)).to include(skipped: true, updates: {}, lesson_status: :superseded)
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    expect(knowledge.count).to eq(2)
  end

  it 'withholds conflicting event content or task references before models after restart' do
    client.process_outcome(**receipt)
    expect(Legion::Apollo::Local).not_to receive(:ingest)
    [{ status: 'task.completed' }, { task_reference: receipt[:task_reference].merge(attempt_id: 'other-attempt') }].each do |fields|
      described_class.reset!
      expect(client.process_outcome(**receipt, **fields)).to include(skipped: true, updates: {}, lesson_status: :unacknowledged)
      expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    end
    expect(knowledge.count).to eq(1)
  end
  it 'keeps tracked receipt content stable when confidence changes across restart' do
    expect(client.process_outcome(**receipt)).to include(lesson_status: :stored)
    described_class.reset!
    observer[:failure_confidence] = 0.6
    observer[:history_limit] = 1

    expect(client.process_outcome(**receipt)).to include(lesson_status: :deduplicated)
    rows = knowledge.order(:id).all
    expect(rows.size).to eq(1)
    expect(rows.first[:content]).not_to include('confidence')
  end

  describe 'operation exclusions' do
    let(:reviewer) { 'Legion::Extensions::Garden::Runners::Monitor' }
    let(:excluded) { [[reviewer, :review], ["::#{reviewer}", 'check']] }

    def record(index:, operation:, method:)
      message = Digest::SHA256.hexdigest("receipt-#{index}")
      client.process_outcome(**receipt, runner_class: operation, function: method, message_id: message)
      message
    end

    it 'keeps the latest matching work across restart when later diagnostics fill the raw window' do
      observer[:history_limit] = 2
      record(index: 0, operation: runner, method: 'earlier')
      work = record(index: 1, operation: runner, method: 'review')
      other = record(index: 2, operation: reviewer, method: 'test')
      check = record(index: 3, operation: reviewer, method: 'check')
      review = record(index: 4, operation: "::#{reviewer}", method: 'review')
      described_class.reset!

      filtered = client.technical_outcomes(exclude_operations: excluded)
      expect(filtered).to include(success: true, invocation_count: 2)
      expect(filtered[:outcomes].map { |row| row[:id] }).to eq [work, other]
      generic = client.technical_outcomes
      expect(generic[:outcomes].map { |row| row[:id] }).to eq [check, review]
      expect(client.technical_outcomes(exclude_operations: [])).to eq(generic)
      expect(knowledge.count).to eq 5
    end

    it 'never treats a malformed row as an excluded diagnostic' do
      client.process_outcome(**receipt)
      knowledge.where(id: knowledge.first[:id]).update(content: '{')
      expect(client.technical_outcomes(exclude_operations: excluded)).to include(success: false, reason: :invalid_history)
    end

    it 'preserves conflicting receipt detection after excluding a later review' do
      observer[:history_limit] = 2
      client.process_outcome(**receipt)
      corrupt_legacy_history
      record(index: 3, operation: reviewer, method: 'review')
      expect(client.technical_outcomes(exclude_operations: excluded)).to include(success: false, reason: :conflicting_outcomes)
    end

    it 'limits source work when a long run of diagnostics has no eligible rows' do
      observer.merge!(history_limit: 1, history_scan_limit: 2)
      client.process_outcome(**receipt)
      2.times { |i| record(index: i, operation: reviewer, method: 'check') }
      expect(client.technical_outcomes(exclude_operations: excluded)).to eq(success: true, outcomes: [], invocation_count: 0)
      observer[:history_scan_limit] = 3
      expect(client.technical_outcomes(exclude_operations: excluded)).to include(invocation_count: 1)
    end

    it 'rejects malformed pairs or an invalid scan limit before reading' do
      expect(Legion::Apollo::Local).not_to receive(:query_by_tags)
      [nil, 'review', ['review'], [[reviewer]], [['', :review]], [[reviewer, true]], [[reviewer, 'bad op']]].each do |invalid|
        expect { client.technical_outcomes(exclude_operations: invalid) }.to raise_error(ArgumentError, /exclude_operations/)
      end
      observer[:history_scan_limit] = 0
      expect { client.technical_outcomes(exclude_operations: excluded) }.to raise_error(ArgumentError, /history_scan_limit/)
    end
  end

  it 'rejects contradictory receipts instead of reporting a recovery' do
    client.process_outcome(**receipt)
    corrupt_legacy_history
    expect(client.technical_outcomes).to include(success: false, reason: :conflicting_outcomes, invocation_count: 0, outcomes: [])
  end

  it 'does not promote untracked lessons, generated content or personal data to tracked evidence' do
    [{ source_agent: 'second' }, { source_channel: 'dream' }, { generated: true }, { role: 'user' }, { gaia_private: true },
     { input: 'personal text' }, { metadata: { source_channel: 'gaia' } }].each_with_index do |fields, index|
      client.process_outcome(**receipt, **fields, message_id: Digest::SHA256.hexdigest(index.to_s))
    end
    client.process_outcome(**receipt.except(:message_id))
    expect(client.technical_outcomes).to eq(success: true, outcomes: [], invocation_count: 0)
  end

  it 'limits after filtering ownership, expiration, scope, source and latest status' do
    client.process_outcome(**receipt)
    first = knowledge.first.except(:id)
    [{ identity_id: 7 }, { identity_principal_id: 8 }, { identity_canonical_name: 'other' }, { access_scope: 'global' },
     { source_agent: 'other' }, { source_channel: 'dream' }, { is_latest: false }, { is_inference: true },
     { expires_at: Time.utc(2000).iso8601(3) }].each do |fields|
      knowledge.insert(first.merge(content: 'invalid', content_hash: Digest::SHA256.hexdigest(fields.to_s)).merge(fields))
    end

    observer[:history_limit] = 1
    expect(client.technical_outcomes).to include(success: true, outcomes: [hash_including(id: receipt[:message_id])])
    observer[:history_scan_limit] = 1
    expect(client.technical_outcomes(exclude_operations: [[runner, :review]])).to include(outcomes: [hash_including(id: receipt[:message_id])])
  end

  it 'keeps malformed or restricted history distinct from an empty healthy read' do
    client.process_outcome(**receipt)
    allow(Legion::Apollo::Helpers::GaiaState).to receive(:protected_row?).and_return(true)
    expect(client.technical_outcomes).to include(success: false, reason: :invalid_history)
    allow(Legion::Apollo::Helpers::GaiaState).to receive(:protected_row?).and_return(false)
    knowledge.where(id: knowledge.first[:id]).update(content: '{')
    expect(client.technical_outcomes).to include(success: false, reason: :invalid_history, outcomes: [])
  end

  it 'marks failed or unacknowledged publication separately from successful model learning' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return({ success: false }, nil,
                                                                { success: true, mode: :deduplicated, id: 42, publication_status: :accepted })
    expect(client.process_outcome(**receipt)).to include(success: true, lesson_status: :unacknowledged)
    expect(client.process_outcome(**receipt, message_id: 'legacy')).to include(success: true, lesson_status: :unacknowledged)
    expect(client.process_outcome(**receipt, message_id: 'prior')).to include(success: true, lesson_status: :deduplicated)
  end

  it 'retries only the unacknowledged write on exact redelivery, without repeating model learning' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return({ success: false }, nil, { success: true, mode: :local, id: 91, publication_status: :accepted })
    expect(client.process_outcome(**receipt)).to include(lesson_status: :unacknowledged)
    expect(described_class.new.process_outcome(**receipt)).to include(skipped: true, lesson_status: :unacknowledged)
    retry_result = client.process_outcome(**receipt)
    expect(retry_result).to include(success: true, skipped: true, reason: :duplicate_outcome, outcome: false, lesson_status: :stored)
    expect(retry_result).not_to have_key(:updates)
    expect(client.process_outcome(**receipt)).not_to have_key(:lesson_status)
    expect(Legion::Apollo::Local).to have_received(:ingest).exactly(3).times
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(1)
  end
  it 'keeps a pending receipt retryable while publication policy blocks it' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return(nil, { success: true, mode: :local, id: 92, publication_status: :accepted })
    expect(client.process_outcome(**receipt)).to include(lesson_status: :unacknowledged)
    learning[:write_to_apollo] = false
    expect(client.process_outcome(**receipt)).to include(skipped: true, reason: :duplicate_outcome)
    learning[:write_to_apollo] = true
    expect(client.process_outcome(**receipt)).to include(skipped: true, lesson_status: :stored)
    expect(Legion::Apollo::Local).to have_received(:ingest).twice
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(1)
  end

  it 'rejects an altered redelivery and a stale failure after a newer recovery' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return(nil, { success: true, mode: :local, id: 13, publication_status: :accepted })
    expect(client.process_outcome(**receipt)).to include(lesson_status: :unacknowledged)
    [{ status: 'task.completed' }, { status: 'task.exception' }, { function: 'changed' }, { runner_class: 'Other' },
     { generated: true }, { gaia_private: true }, { input: 'other' }].each do |fields|
      expect(client.process_outcome(**receipt, **fields)).not_to have_key(:lesson_status)
    end
    expect(client.process_outcome(**receipt, status: 'task.completed', message_id: Digest::SHA256.hexdigest('second'))).to include(lesson_status: :stored)
    expect(client.process_outcome(**receipt)).not_to have_key(:lesson_status)
    expect(Legion::Apollo::Local).to have_received(:ingest).twice
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(2)
  end

  it 'claims a pending write before calling Apollo and leaves the models available during publication' do
    writer = Legion::Apollo::Local
    allow(writer).to receive(:ingest).and_return(nil)
    expect(client.process_outcome(**receipt)).to include(lesson_status: :unacknowledged)
    expect(writer).to receive(:ingest).once do
      expect(described_class.outcome_mutex.owned?).to be(false)
      duplicate = described_class.new.process_outcome(**receipt)
      expect(duplicate).to include(reason: :duplicate_outcome)
      expect(duplicate).not_to have_key(:lesson_status)
      { success: true, mode: :deduplicated, id: 42, publication_status: :accepted }
    end
    expect(client.process_outcome(**receipt)).to include(lesson_status: :deduplicated)
    expect(client.process_outcome(**receipt)).not_to have_key(:lesson_status)
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(1)
  end

  it 'recovers independent failures after a temporary outage and checks the current publication policy' do
    first = receipt
    second = receipt.merge(message_id: Digest::SHA256.hexdigest('second'))
    allow(Legion::Apollo::Local).to receive(:ingest).and_return(nil, nil, { success: true, mode: :local, id: 13, publication_status: :accepted },
                                                                { success: true, mode: :local, id: 14, publication_status: :accepted })
    [first, second].each { |event| expect(client.process_outcome(**event)).to include(lesson_status: :unacknowledged) }
    observer[:enabled] = false
    expect(client.process_outcome(**first)).to include(reason: :disabled)
    observer[:enabled] = true
    [first, second].each { |event| expect(client.process_outcome(**event)).to include(lesson_status: :stored) }
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(2)
  end
  it 'keeps recovery publication after an older tracked write pauses' do
    first = receipt
    second = receipt.merge(status: 'task.completed', message_id: Digest::SHA256.hexdigest('second'))
    paused = Queue.new
    release = Queue.new
    blocked = false
    allow(Legion::Apollo::Local).to receive(:ingest).and_wrap_original do |original, **options|
      if !blocked && options[:content].include?(first[:message_id])
        blocked = true
        paused << true
        release.pop
      end
      original.call(**options)
    end

    older = Thread.new { client.process_outcome(**first) }
    expect(paused.pop(timeout: 4)).to be(true)
    newer = Thread.new { client.process_outcome(**second) }
    expect(newer.join(4)&.value).to include(lesson_status: :stored)
    release << true
    expect(older.join(4)&.value).to include(lesson_status: :unacknowledged)
    rows = knowledge.order(:id).all
    expect(Legion::JSON.load(rows.last[:content])).to include(outcome: 'success')
    expect(rows.size).to eq(1)
    expect(client.process_outcome(**first)).not_to have_key(:lesson_status)
    described_class.reset!
    expect(client.process_outcome(**first)).to include(skipped: true, updates: {}, lesson_status: :unacknowledged)
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    expect(knowledge.count).to eq(1)
  ensure
    release&.push(true)
    older&.join(4)
    newer&.join(4)
  end

  it 'checks policy and provider availability before any query' do
    expect(Legion::Apollo::Local).not_to receive(:query_by_tags)
    observer[:enabled] = false
    expect(client.technical_outcomes).to include(success: false, reason: :disabled)
    observer[:enabled] = true
    learning[:write_to_apollo] = false
    expect(client.technical_outcomes).to include(success: false, reason: :disabled)
    learning[:write_to_apollo] = true
    allow(Legion::Apollo::Local).to receive(:started?).and_return(false)
    expect(client.technical_outcomes).to include(success: false, reason: :unavailable)
  end

  it 'keeps legacy model updates and ordinary lessons without inventing durable task identity' do
    legacy = receipt.except(:task_reference)
    expect(Legion::Apollo::Local).not_to receive(:query_by_tags)
    expect(client.process_outcome(**legacy)).to include(success: true, lesson_status: :unavailable)
    expect(knowledge.count).to eq(0)
    expect(client.process_outcome(legacy.except(:message_id))).to include(success: true, lesson_status: :stored)
    expect(Legion::JSON.load(knowledge.first[:content])).not_to have_key(:task_reference)
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(2)
  end

  it 'continues reading historical valid receipts that have no task reference' do
    lesson = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::LessonBuilder.build(
      runner_class: runner, function: 'grow', domain: 'garden', success: false, source_agent: source
    ).except(:recorded_at, :confidence).merge(event_id: receipt[:message_id])
    expect(Legion::Apollo::Local.ingest(content: Legion::JSON.dump(lesson), source_agent: source, source_channel: 'task_outcome',
                                        scope: :local, access_scope: 'private')).to include(success: true)
    expected = { id: receipt[:message_id], runner_class: runner, function: 'grow', success: false, at: timestamp.to_i }
    expect(client.technical_outcomes).to include(success: true, invocation_count: 1, outcomes: [expected])
  end

  it 'keeps an unavailable predecessor unresolved instead of preparing against later history' do
    allow(Legion::Apollo::Local).to receive(:query_by_tags).and_return(success: false, complete: false, results: [], error: :storage_error)
    expect(Legion::Apollo::Local).not_to receive(:ingest)
    expect(client.process_outcome(**receipt)).to include(success: true, lesson_status: :unacknowledged)
    expect(client.process_outcome(**receipt)).to include(skipped: true, lesson_status: :unacknowledged)
    expect(Legion::Apollo::Local).to have_received(:query_by_tags).once
    expect(described_class.processed_outcomes.values.first).to include(publication_prepared: false)
  end

  it 'rejects incomplete scoped reads and older optional providers without broadening the query' do
    allow(Legion::Apollo::Local).to receive(:query_by_tags).and_return(success: true, results: [])
    expect(client.technical_outcomes).to include(success: false, reason: :incomplete_history)
    allow(Gem.loaded_specs.fetch('legion-apollo')).to receive(:version).and_return(Gem::Version.new('0.5.20'))
    expect(client.technical_outcomes).to include(success: false, reason: :unavailable)
    expect(Legion::Apollo::Local).to have_received(:query_by_tags).once
  end

  it 'preserves typed history failures and rejects incomplete collections instead of measuring emptiness' do
    { not_started: :unavailable, source_changed: :unavailable, protected_history: :invalid_history, storage_error: :storage_error }.each do |error, reason|
      allow(Legion::Apollo::Local).to receive(:query_by_tags).and_return(success: false, complete: false, results: [], count: 0, error: error)
      expect(client.technical_outcomes).to eq(success: false, reason: reason, outcomes: [], invocation_count: 0)
    end
    [{ success: true, complete: false, results: [], count: 0 }, { success: true, complete: true, results: [], count: 1 }].each do |response|
      allow(Legion::Apollo::Local).to receive(:query_by_tags).and_return(response)
      expect(client.technical_outcomes).to include(success: false, reason: :incomplete_history)
    end
  end

  it 'requires the original descending ID window even when row timestamps are equal' do
    client.process_outcome(**receipt)
    client.process_outcome(**receipt, message_id: Digest::SHA256.hexdigest('next'))
    allow(Legion::Apollo::Local).to receive(:query_by_tags).and_wrap_original do |original, **options|
      response = original.call(**options)
      response.merge(results: response.fetch(:results).reverse)
    end
    expect(client.technical_outcomes).to include(success: false, reason: :incomplete_history)
  end

  it 'keeps source scopes independent and never holds a Learning lock during a native read or write' do
    state = Legion::Extensions::Agentic::Learning::OutcomeListener::Helpers::ListenerState
    targets = %w[a b].map { |scope| [source, runner, 'grow', scope * 64] }
    %i[query_by_tags ingest].each do |method|
      allow(Legion::Apollo::Local).to receive(method).and_wrap_original do |original, **options|
        expect(described_class.outcome_mutex.owned?).to be(false)
        targets.each { |target| expect(state.target_lock(target: target).owned?).to be(false) }
        original.call(**options)
      end
    end
    allow(Legion::Apollo::Local).to receive(:ingest).with(hash_including(publication: hash_including(event_id: receipt[:message_id]))).and_return(nil)
    expect(client.process_outcome(**receipt)).to include(lesson_status: :unacknowledged)
    other = receipt.merge(status: 'task.completed', message_id: Digest::SHA256.hexdigest('other-scope'),
                          task_reference: receipt[:task_reference].merge(scope_sha256: 'b' * 64))
    expect(client.process_outcome(**other)).to include(lesson_status: :stored)
    expect(client.process_outcome(**receipt)).to include(skipped: true, lesson_status: :unacknowledged)
  end

  it 'selects receipts only from the configured observer on every call' do
    client.process_outcome(**receipt)
    observer[:observer_source] = 'worker:second'
    expect(client.technical_outcomes).to eq(success: true, outcomes: [], invocation_count: 0)
    client.process_outcome(**receipt, source_agent: 'worker:second', status: 'task.completed', message_id: Digest::SHA256.hexdigest('second-observer'))
    expect(client.technical_outcomes).to include(outcomes: [hash_including(success: true)])
    observer[:observer_source] = source
    expect(client.technical_outcomes).to include(outcomes: [hash_including(success: false)])
  end

  it 'reports the original SQLite failure without converting programming mistakes into empty history' do
    error = IOError.new('busy')
    allow(Legion::Apollo::Local).to receive(:query_by_tags).and_raise(error)
    expect(client).to receive(:handle_exception).with(error, level: :warn, operation: :read_technical_outcomes)
    expect(client.technical_outcomes).to include(success: false, reason: :storage_error)
    allow(Legion::Apollo::Local).to receive(:query_by_tags).and_raise(NoMethodError)
    expect { client.technical_outcomes }.to raise_error(NoMethodError)
  end
end
