# frozen_string_literal: true

require 'spec_helper'
require 'digest/sha2'
require 'legion/extensions/agentic/learning/outcome_listener/client'

RSpec.describe Legion::Extensions::Agentic::Learning::OutcomeListener::Client, '#technical_outcomes' do
  include_context 'isolated learning settings'

  subject(:client) { described_class.new }

  let(:database) { Sequel.sqlite }
  let(:source) { 'system:task_observer' }
  let(:runner) { 'Legion::Extensions::Garden::Runners::Seeds' }
  let(:receipt) { { source_agent: source, runner_class: runner, function: 'grow', status: 'task.failed', message_id: Digest::SHA256.hexdigest('first') } }
  let(:timestamp) { Time.utc(2026, 1, 1) }
  let(:observer) { learning[:outcome_listener] }

  before do
    described_class.reset!
    stub_const('Legion::Apollo::Helpers::GaiaState', Module.new)
    allow(Legion::Apollo::Helpers::GaiaState).to receive_messages(restricted?: false, protected_row?: false)
    stub_const('Legion::Apollo::Local', Module.new)
    allow(Legion::Apollo::Local).to receive(:started?).and_return(true)
    allow(client).to receive(:local_data_connection).and_return(database)
    database.create_table(:local_knowledge) do
      primary_key :id
      String :content
      String :source_agent
      String :source_channel
      String :tags
      String :created_at
      String :expires_at
      String :access_scope
      String :identity_canonical_name
      Integer :identity_principal_id
      Integer :identity_id
      TrueClass :is_inference, default: false
      TrueClass :is_latest, default: true
    end

    store = Class.new(Sequel::Model(database)) do
      set_dataset :local_knowledge

      def self.on(database:, **)
        raise 'read on a different database' unless db.equal?(database)

        dataset.naked
      end

      dataset_module do
        def active(now:, **)
          where { expires_at > now }
        end
      end
    end
    stub_const('Legion::Data::Model::Local::Apollo::Knowledge', store)
    allow(Legion::Apollo::Local).to receive(:ingest) do |**options|
      row = options.slice(:content, :source_agent, :source_channel, :access_scope)
      row.merge!(tags: Legion::JSON.dump(options[:tags]), created_at: timestamp.iso8601(3), expires_at: Time.utc(2099).iso8601(3))
      id = Legion::Data::Model::Local::Apollo::Knowledge.insert(row)
      { success: true, id: id }
    end
  end

  after { database.disconnect }

  it 'returns only projected execution fields in insertion order after the listener restarts' do
    first = client.process_outcome(**receipt)
    expect(first).to include(success: true, outcome: false, lesson_status: :stored)
    described_class.reset!
    second = Digest::SHA256.hexdigest('second')
    client.process_outcome(**receipt, status: 'task.completed', message_id: second)

    expected = { runner_class: runner, function: 'grow', at: timestamp.to_i }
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
      writes.one? ? nil : { success: true, id: 42 }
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
      { outcome_code: 'validation_failed' }
    ]
    invalid.each_with_index do |fields, index|
      client.process_outcome(**receipt, **fields, message_id: Digest::SHA256.hexdigest("invalid-observation-#{index}"))
    end
    expect(client.technical_outcomes).to include(success: true, invocation_count: 0, outcomes: [])
    expect(database[:local_knowledge].select_map(:content).join).not_to include('private diagnostic body')
  end

  it 'deduplicates replays across restarts and keeps the first write timestamp' do
    client.process_outcome(**receipt)
    described_class.reset!
    client.process_outcome(**receipt)
    rows = Legion::Data::Model::Local::Apollo::Knowledge.order(:id).all
    expect(rows.last[:content]).to eq(rows.first[:content])
    rows.last.update(created_at: Time.utc(2026, 1, 9).iso8601(3))
    expect(client.technical_outcomes).to include(invocation_count: 1, outcomes: [hash_including(at: timestamp.to_i)])
  end
  it 'keeps tracked receipt content stable when confidence changes across restart' do
    allow(Legion::Apollo::Local).to receive(:ingest) do |**options|
      existing = Legion::Data::Model::Local::Apollo::Knowledge.where(content: options[:content]).first
      next({ success: true, mode: :deduplicated }) if existing

      row = options.slice(:content, :source_agent, :source_channel, :access_scope)
      row.merge!(tags: Legion::JSON.dump(options[:tags]), created_at: timestamp.iso8601(3), expires_at: Time.utc(2099).iso8601(3))
      { success: true, id: Legion::Data::Model::Local::Apollo::Knowledge.insert(row) }
    end
    expect(client.process_outcome(**receipt)).to include(lesson_status: :stored)
    described_class.reset!
    observer[:failure_confidence] = 0.6
    observer[:history_limit] = 1

    expect(client.process_outcome(**receipt)).to include(lesson_status: :deduplicated)
    rows = Legion::Data::Model::Local::Apollo::Knowledge.order(:id).all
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
      expect(Legion::Data::Model::Local::Apollo::Knowledge.count).to eq 5
    end

    it 'never treats a malformed row as an excluded diagnostic' do
      client.process_outcome(**receipt)
      Legion::Data::Model::Local::Apollo::Knowledge.first.update(content: '{')
      expect(client.technical_outcomes(exclude_operations: excluded)).to include(success: false, reason: :invalid_history)
    end

    it 'preserves conflicting receipt detection after excluding a later review' do
      observer[:history_limit] = 2
      client.process_outcome(**receipt)
      described_class.reset!
      client.process_outcome(**receipt, status: 'task.completed')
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
      expect(client).not_to receive(:local_data_connection)
      [nil, 'review', ['review'], [[reviewer]], [['', :review]], [[reviewer, true]], [[reviewer, 'bad op']]].each do |invalid|
        expect { client.technical_outcomes(exclude_operations: invalid) }.to raise_error(ArgumentError, /exclude_operations/)
      end
      observer[:history_scan_limit] = 0
      expect { client.technical_outcomes(exclude_operations: excluded) }.to raise_error(ArgumentError, /history_scan_limit/)
    end
  end

  it 'rejects contradictory receipts instead of reporting a recovery' do
    client.process_outcome(**receipt)
    described_class.reset!
    client.process_outcome(**receipt, status: 'task.completed')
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
    first = Legion::Data::Model::Local::Apollo::Knowledge.first.values.except(:id)
    [{ identity_id: 7 }, { identity_principal_id: 8 }, { identity_canonical_name: 'other' }, { access_scope: 'global' },
     { source_agent: 'other' }, { source_channel: 'dream' }, { is_latest: false }, { is_inference: true },
     { expires_at: Time.utc(2000).iso8601(3) }].each do |fields|
      Legion::Data::Model::Local::Apollo::Knowledge.insert(first.merge(content: 'invalid').merge(fields))
    end

    observer[:history_limit] = 1
    expect(client.technical_outcomes).to include(success: true, outcomes: [hash_including(id: receipt[:message_id])])
    observer[:history_scan_limit] = 1
    expect(client.technical_outcomes(exclude_operations: [[runner, :review]])).to include(outcomes: [hash_including(id: receipt[:message_id])])
    newer = Digest::SHA256.hexdigest('newer')
    client.process_outcome(**receipt, message_id: newer)
    expect(client.technical_outcomes).to include(outcomes: [hash_including(id: newer)], invocation_count: 1)
  end

  it 'keeps malformed or restricted history distinct from an empty healthy read' do
    client.process_outcome(**receipt)
    allow(Legion::Apollo::Helpers::GaiaState).to receive(:protected_row?).and_return(true)
    expect(client.technical_outcomes).to include(success: false, reason: :invalid_history)
    allow(Legion::Apollo::Helpers::GaiaState).to receive(:protected_row?).and_return(false)
    Legion::Data::Model::Local::Apollo::Knowledge.first.update(content: '{')
    expect(client.technical_outcomes).to include(success: false, reason: :invalid_history, outcomes: [])
  end

  it 'marks failed or unacknowledged publication separately from successful model learning' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return({ success: false }, nil, { success: true, mode: :deduplicated })
    expect(client.process_outcome(**receipt)).to include(success: true, lesson_status: :unacknowledged)
    expect(client.process_outcome(**receipt, message_id: 'legacy')).to include(success: true, lesson_status: :unacknowledged)
    expect(client.process_outcome(**receipt, message_id: 'prior')).to include(success: true, lesson_status: :deduplicated)
  end

  it 'retries only the unacknowledged write on exact redelivery, without repeating model learning' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return({ success: false }, nil, { success: true, id: 91 })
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
    allow(Legion::Apollo::Local).to receive(:ingest).and_return(nil, { success: true, id: 92 })
    expect(client.process_outcome(**receipt)).to include(lesson_status: :unacknowledged)
    learning[:write_to_apollo] = false
    expect(client.process_outcome(**receipt)).to include(skipped: true, reason: :duplicate_outcome)
    learning[:write_to_apollo] = true
    expect(client.process_outcome(**receipt)).to include(skipped: true, lesson_status: :stored)
    expect(Legion::Apollo::Local).to have_received(:ingest).twice
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(1)
  end

  it 'rejects an altered redelivery and a stale failure after a newer recovery' do
    allow(Legion::Apollo::Local).to receive(:ingest).and_return(nil, { success: true, id: 13 })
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
      { success: true, mode: :deduplicated }
    end
    expect(client.process_outcome(**receipt)).to include(lesson_status: :deduplicated)
    expect(client.process_outcome(**receipt)).not_to have_key(:lesson_status)
    expect(described_class.meta_client.meta_learning_stats[:episode_count]).to eq(1)
  end

  it 'recovers independent failures after a temporary outage and checks the current publication policy' do
    first = receipt
    second = receipt.merge(message_id: Digest::SHA256.hexdigest('second'))
    allow(Legion::Apollo::Local).to receive(:ingest).and_return(nil, nil, { success: true, id: 13 }, { success: true, id: 14 })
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
    allow(Legion::Apollo::Local).to receive(:ingest) do |**options|
      paused << true if options[:content].include?(first[:message_id])
      release.pop if options[:content].include?(first[:message_id])
      row = options.slice(:content, :source_agent, :source_channel, :access_scope)
      row.merge!(tags: Legion::JSON.dump(options[:tags]), created_at: timestamp.iso8601(3), expires_at: Time.utc(2099).iso8601(3))
      { success: true, id: Legion::Data::Model::Local::Apollo::Knowledge.insert(row) }
    end

    older = Thread.new { client.process_outcome(**first) }
    expect(paused.pop(timeout: 4)).to be(true)
    newer = Thread.new { client.process_outcome(**second) }
    release << true
    expect(older.join(4)&.value).to include(lesson_status: :stored)
    expect(newer.join(4)&.value).to include(lesson_status: :stored)
    rows = Legion::Data::Model::Local::Apollo::Knowledge.order(:id).all
    expect(Legion::JSON.load(rows.last[:content])).to include(outcome: 'success')
  end

  it 'checks policy and provider availability before any query' do
    expect(client).not_to receive(:local_data_connection)
    observer[:enabled] = false
    expect(client.technical_outcomes).to include(success: false, reason: :disabled)
    observer[:enabled] = true
    learning[:write_to_apollo] = false
    expect(client.technical_outcomes).to include(success: false, reason: :disabled)
    learning[:write_to_apollo] = true
    hide_const('Legion::Data::Model::Local::Apollo::Knowledge')
    expect(client.technical_outcomes).to include(success: false, reason: :unavailable)
  end

  it 'selects receipts only from the configured observer on every call' do
    client.process_outcome(**receipt)
    observer[:observer_source] = 'worker:second'
    expect(client.technical_outcomes).to eq(success: true, outcomes: [], invocation_count: 0)
    client.process_outcome(**receipt, source_agent: 'worker:second', status: 'task.completed')
    expect(client.technical_outcomes).to include(outcomes: [hash_including(success: true)])
    observer[:observer_source] = source
    expect(client.technical_outcomes).to include(outcomes: [hash_including(success: false)])
  end

  it 'reports the original SQLite failure without converting programming mistakes into empty history' do
    error = Sequel::PoolTimeout.new('busy')
    allow(client).to receive(:local_data_connection).and_raise(error)
    expect(client).to receive(:handle_exception).with(error, level: :warn, operation: :read_technical_outcomes)
    expect(client.technical_outcomes).to include(success: false, reason: :storage_error)
    allow(client).to receive(:local_data_connection).and_raise(NoMethodError)
    expect { client.technical_outcomes }.to raise_error(NoMethodError)
  end
end
