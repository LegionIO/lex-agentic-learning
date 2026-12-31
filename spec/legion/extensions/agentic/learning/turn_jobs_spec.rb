# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/agentic/learning/runners/turns'

RSpec.describe Legion::Extensions::Agentic::Learning::TurnJobs do
  include_context 'isolated learning settings'

  let(:extension) { Legion::Extensions::Agentic::Learning }
  let(:runner) { Legion::Extensions::Agentic::Learning::Runners::Turns }
  let(:target) { { runner_module: runner, class_methods: { interpret: {} } } }
  let(:handle) { double('Learning registration', dispatchable?: true) }
  let(:principal) { Legion::Rbac::Principal.new(id: 'installation', type: :worker) }
  let(:queue) { [] }
  let(:calls) { [] }
  let(:releases) { [] }
  let(:cleanup) { -> { releases << :unused } }
  let(:operation) do
    lambda {
      calls << Thread.current
      { success: true, status: :learned, body: 'private' }
    }
  end

  before do
    stub_const('Legion::Dispatch', Module.new)
    stub_const('Legion::Ingress', Module.new)
    stub_const('Legion::Rbac::Principal', Struct.new(:id, :type, keyword_init: true))
    allow(Legion::Extensions).to receive(:extension_handle).with('lex-agentic-learning').and_return(handle)
    allow(extension).to receive(:runners).and_return(turns: target)
    allow(Legion::Dispatch).to receive(:submit) do |&work|
      queue << work
      true
    end
    allow(Legion::Ingress).to receive(:run) do |payload:, **|
      runner.interpret(**payload.fetch(:args), task_id: 71)
    end
  end

  after { described_class.reset! }

  def submit(**)
    described_class.submit(principal: principal, operation: operation, cleanup: cleanup, **)
  end

  it 'exposes only the local interpret job and no host hooks' do
    expect(runner.public_instance_methods(false)).to eq([:interpret])
    expect(runner.methods(false)).to be_empty
    expect(runner.skip_routes).to eq([:interpret])
    expect(extension.remote_invocable?).to be(false)
    expect(extension.mcp_tools?).to be(false)
  end

  it 'distinguishes a missing host from a loading or disabled registration without reading policy' do
    expect(extension).not_to receive(:settings)
    allow(Legion::Extensions).to receive(:extension_handle).and_return(nil)
    expect(described_class.hosted?).to be(false)
    expect(described_class.available?).to be(false)
    expect(submit).to eq(success: false, status: :unavailable)
    allow(Legion::Extensions).to receive(:extension_handle).and_return(handle)
    allow(handle).to receive(:dispatchable?).and_return(false)
    expect(described_class.hosted?).to be(true)
    expect(described_class.available?).to be(false)
    allow(handle).to receive(:dispatchable?).and_return(true)
    allow(extension).to receive(:runners).and_return({})
    expect(described_class.available?).to be(false)
    allow(extension).to receive(:runners).and_return(turns: { runner_module: runner, class_methods: {} })
    expect(described_class.available?).to be(false)
    expect(queue).to be_empty
    expect(releases).to eq([:unused])
  end

  it 'delivers only a random reference through Ingress and reports only the disposition' do
    expect(described_class.available?).to be(true)
    expect(submit).to eq(success: true, status: :queued)
    expect(calls).to be_empty
    expect(Legion::Ingress).not_to have_received(:run)
    worker = Thread.new(&queue.fetch(0))
    expect(worker.join(4)&.value).to eq(success: true, status: :learned)
    expect(calls).to eq([worker])
    expect(Legion::Ingress).to have_received(:run).with(
      runner_class: runner, function: 'interpret', source: 'lex-agentic-learning', principal: principal,
      payload: { args: { operation_id: a_string_matching(/\A[0-9a-f]{64}\z/) } },
      generate_task: true, check_subtask: false
    ).once
    queue.first.call
    expect(calls.size).to eq(1)
    expect(releases).to be_empty
  end

  it 'rejects non-workers and callbacks requiring arguments before scheduling' do
    expect(submit(principal: nil)).to include(status: :invalid)
    expect(submit(principal: Legion::Rbac::Principal.new(id: 'reader', type: :human))).to include(status: :invalid)
    expect(submit(operation: ->(input:) { input })).to include(status: :invalid)
    expect(submit(operation: :unknown)).to include(status: :invalid)
    expect(queue).to be_empty
    expect(releases.size).to eq(4)
  end

  it 'offers a local check only to callbacks opting in by keyword' do
    predicate = nil
    callback = lambda do |current: nil|
      predicate = current
      calls << current&.call
      { success: true, status: :interpreted }
    end
    expect(submit(operation: callback)).to include(status: :queued)
    expect(queue.first.call).to eq(success: true, status: :interpreted)
    expect(calls).to eq([true])
    expect(predicate.call).to be(false)
    expect(Legion::Ingress).to have_received(:run).with(
      hash_including(payload: { args: { operation_id: a_string_matching(/\A[0-9a-f]{64}\z/) } })
    )
    submit(operation: lambda do |**options|
      calls << options
      { success: true, status: :learned }
    end)
    expect(queue.last.call).to include(status: :learned)
    expect(calls.last).to eq({})
    expect(submit(operation: ->(current:) { current.call })).to include(status: :invalid)
  end
  it 'drains every retired cleanup before re-raising the first failure' do
    first = RuntimeError.new('first cleanup broken')
    second = IOError.new('second cleanup broken')
    submit(cleanup: -> { raise first })
    submit(cleanup: -> { releases << :second })
    submit(cleanup: -> { raise second })
    expect(described_class).to receive(:handle_exception).with(second, level: :warn, operation: :turn_reset_cleanup)

    expect { described_class.reset! }.to raise_error(RuntimeError) { |error| expect(error).to equal(first) }
    expect(releases).to eq([:second])
  end

  %i[reset replacement disabled during_lookup].each do |change|
    it "invalidates a running operation before a delayed write on #{change}" do
      committed = []
      callback = lambda do |current: nil|
        calls << current&.call
        case change
        when :reset then described_class.reset!
        when :replacement then allow(extension).to receive(:runners).and_return(turns: target.dup)
        when :disabled then learning[:turn_jobs][:max_pending] = 0
        when :during_lookup
          allow(extension).to receive(:runners) do
            described_class.reset!
            { turns: target }
          end
        end
        accepted = current&.call
        calls << accepted
        committed << :late_result if accepted
        { success: true, status: :learned }
      end
      expect(submit(operation: callback)).to include(status: :queued)
      expect(queue.first.call).to eq(success: false, status: :cancelled)
      expect(calls).to eq([true, false])
      expect(committed).to be_empty
      expect(releases).to be_empty
    end
  end

  it 'refuses an unissued ID, a premature invocation and a replay' do
    id = 'c' * 64
    allow(SecureRandom).to receive(:hex).with(32).and_return(id)
    submit
    [nil, 'private', 'f' * 64, id].each do |key|
      expect(runner.interpret(operation_id: key, operation: operation)).to eq(success: false, status: :stale)
    end
    expect(calls).to be_empty
    expect(queue.first.call).to include(status: :learned)
    expect(runner.interpret(operation_id: id)).to include(status: :stale)
    expect(calls.size).to eq(1)
  end

  context 'when the host tracks the current interpretation' do
    let(:task) { { task_id: 71, runner_class: runner.name, function: 'interpret' } }

    before do
      stub_const('Legion::Runner', Module.new)
      stub_const('Legion::Runner::Outcome', Module.new)
      stub_const('Legion::Context', Module.new)
      allow(Legion::Context).to receive(:current_task_context).and_return(task)
    end

    it 'separates stale and cancelled work from failed attempts' do
      { stale: 'task.skipped', cancelled: 'task.cancelled', failed: :failed, deferred: :deferred, unavailable: :unavailable }.each do |input, status|
        submit(operation: -> { { success: false, status: input, reason: :expired, details: 'not a trusted disposition' } })
        expect(queue.last.call).to eq(success: false, status: status)
      end
      expect(runner.interpret(operation_id: 'f' * 64, task_id: 71)).to eq(success: false, status: 'task.skipped')
      expect(runner.interpret(operation_id: 'invalid', task_id: 71)).to eq(success: false, status: :stale)
    end

    it 'skips a screened interpretation without concealing storage or provider failures' do
      submit(operation: -> { { success: false, status: :deferred, reason: :ineligible } })
      expect(queue.last.call).to eq(success: false, status: 'task.skipped')
      submit(operation: -> { { success: false, status: :deferred, reason: :storage_error } })
      expect(queue.last.call).to eq(success: false, status: :deferred)
      submit(operation: -> { { success: false, status: :failed, reason: :ineligible } })
      expect(queue.last.call).to eq(success: false, status: :failed)
      allow(Legion::Context).to receive(:current_task_context).and_return(nil)
      submit(operation: -> { { success: false, status: :deferred, reason: :ineligible } })
      expect(queue.last.call).to eq(success: false, status: :deferred)
    end

    it 'skips a callback whose deadline passed during ingress and releases it once' do
      learning[:turn_jobs][:queue_timeout] = 1
      now = 10.0
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
      allow(Legion::Ingress).to receive(:run) do |payload:, **|
        now += 2
        runner.interpret(**payload.fetch(:args), task_id: 71)
      end
      submit
      expect(queue.last.call).to eq(success: false, status: 'task.skipped')
      expect(calls).to be_empty
      expect(releases).to eq([:unused])
    end

    it 'keeps the standalone result when the task, runner or operation differs' do
      [nil, task.merge(task_id: 72), task.merge(runner_class: 'Other'), task.merge(function: 'other')].each do |current|
        allow(Legion::Context).to receive(:current_task_context).and_return(current)
        submit(operation: -> { { success: false, status: :stale } })
        expect(queue.last.call).to eq(success: false, status: :stale)
      end
    end
  end
  context 'when the host lacks runner outcome canonicalization' do
    let(:task) { { task_id: 71, runner_class: runner.name, function: 'interpret' } }

    before do
      stub_const('Legion::Context', Module.new)
      allow(Legion::Context).to receive(:current_task_context).and_return(task)
    end

    it 'keeps standalone dispositions for older hosts' do
      expect(defined?(Legion::Runner::Outcome)).to be_nil
      submit(operation: -> { { success: false, status: :stale } })
      expect(queue.last.call).to eq(success: false, status: :stale)
      submit(operation: -> { { success: false, status: :cancelled } })
      expect(queue.last.call).to eq(success: false, status: :cancelled)
    end
  end

  it 'releases a refused dispatch and a worker denied at Ingress once each' do
    allow(Legion::Dispatch).to receive(:submit).and_return(false)
    expect(submit).to eq(success: false, status: :rejected)
    allow(Legion::Dispatch).to receive(:submit).and_yield.and_return(true)
    allow(Legion::Ingress).to receive(:run).and_return(success: false, status: 'task.blocked')
    expect(submit).to eq(success: true, status: :queued)
    described_class.reset!
    expect(calls).to be_empty
    expect(releases.size).to eq(2)
  end

  it 'propagates a failed handoff and restores capacity' do
    learning[:turn_jobs][:max_pending] = 1
    failure = IOError.new('dispatcher offline')
    allow(Legion::Dispatch).to receive(:submit).and_raise(failure)
    expect { submit }.to raise_error(IOError) { |error| expect(error).to equal(failure) }
    allow(Legion::Dispatch).to receive(:submit).and_yield.and_return(true)
    expect(submit).to include(status: :queued)
    expect(releases).to eq([:unused])
  end

  it 'drops a stale registration and a reset queue without running either operation' do
    submit
    allow(extension).to receive(:runners).and_return(turns: target.dup)
    queue.first.call
    submit
    described_class.reset!
    queue.last.call
    expect(Legion::Ingress).not_to have_received(:run)
    expect(calls).to be_empty
    expect(releases.size).to eq(2)
    expect(submit).to include(status: :queued)
    expect(queue.last.call).to include(status: :learned)
  end

  it 'never lets an old worker claim a matching reference from a new boot' do
    allow(SecureRandom).to receive(:hex).with(32).and_return('1' * 64)
    submit
    described_class.reset!
    submit
    queue.first.call
    expect(Legion::Ingress).not_to have_received(:run)
    expect(calls).to be_empty
    expect(queue.last.call).to include(status: :learned)
    expect(releases).to eq([:unused])
  end

  it 'accepts method cleanup and leaves no submission on a missing worker service' do
    hide_const('Legion::Rbac::Principal')
    unused = [:pending]
    expect(described_class.available?).to be(false)
    result = described_class.submit(principal: nil, operation: operation, cleanup: unused.method(:clear))
    expect(result).to eq(success: false, status: :unavailable)
    expect(unused).to be_empty
    expect(queue).to be_empty
  end

  it 'expires a queued item on the next submission and checks the deadline before delivery' do
    learning[:turn_jobs] = { max_pending: 1, queue_timeout: 2 }
    now = 10.0
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
    expect(submit).to include(status: :queued)
    expect(submit).to include(status: :full)
    now += 2
    expect(submit).to include(status: :queued)
    expect(releases.size).to eq(2)
    now += 2
    queue.each(&:call)
    expect(releases.size).to eq(3)
    expect(calls).to be_empty
    expect(Legion::Ingress).not_to have_received(:run)
  end

  it 'counts running work against capacity and never credits a retired worker' do
    learning[:turn_jobs][:max_pending] = 1
    entered = Queue.new
    resume = Queue.new
    submit(operation: lambda {
      entered << true
      raise 'worker timeout' unless resume.pop(timeout: 8)

      { success: true, status: :learned }
    })
    worker = Thread.new(&queue.first)
    expect(entered.pop(timeout: 4)).to be(true)
    expect(submit).to eq(success: false, status: :full)
    described_class.reset!
    expect(submit).to eq(success: true, status: :queued)
    resume << true
    expect(worker.join(4)&.value).to eq(success: false, status: :cancelled)
    expect(queue.last.call).to include(status: :learned)
    expect(releases).to eq([:unused])
  ensure
    resume&.push(true)
    worker&.join(4)
  end

  it 'does not swallow programmer errors or clean up an operation that already owns its work' do
    learning[:turn_jobs][:max_pending] = 1
    failure = NoMethodError.new('broken call')
    submit(operation: -> { raise failure })
    expect { queue.first.call }.to raise_error(NoMethodError) { |error| expect(error).to equal(failure) }
    expect(releases).to be_empty
    expect(submit).to include(status: :queued)
    expect(queue.last.call).to include(status: :learned)
  end

  it 'checks the current overlay on admission and delivery without retaining it' do
    expect(submit).to include(status: :queued)
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { turn_jobs: { max_pending: 0 } } } }) do
      expect(described_class.available?).to be(false)
      expect(submit).to include(status: :unavailable)
      queue.first.call
    end

    expect(calls).to be_empty
    expect(releases).to eq(%i[unused unused])
    expect(described_class.available?).to be(true)
    expect(submit).to include(status: :queued)
    expect(queue.last.call).to include(status: :learned)
  end

  it 'rejects invalid queue settings before dispatch and releases the reservation' do
    [false, { queue_timeout: 0 }, { max_pending: 1.5 }].each do |policy|
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { turn_jobs: policy } } }) do
        expect { described_class.available? }.to raise_error(ArgumentError, /turn_jobs/)
        expect { submit }.to raise_error(ArgumentError, /turn_jobs/)
      end
    end
    expect(releases.size).to eq(3)
    expect(queue).to be_empty
  end

  it 'releases work when disabled and validates the live queue limits' do
    submit
    learning[:turn_jobs][:max_pending] = 0
    expect(described_class.available?).to be(false)
    expect(submit).to include(status: :unavailable)
    queue.first.call
    expect(releases.size).to eq(2)
    expect(calls).to be_empty
    learning[:turn_jobs][:max_pending] = -1
    expect { submit }.to raise_error(ArgumentError, /max_pending/)
    learning[:turn_jobs] = { max_pending: 1, queue_timeout: Float::NAN }
    expect { submit }.to raise_error(ArgumentError, /queue_timeout/)
    expect(releases.size).to eq(4)
  end

  describe 'native lifecycle logs' do
    let(:events) { [] }

    before do
      %i[debug info warn].each do |level|
        allow(described_class.log).to receive(level) do |message, **fields|
          events << [level, message, fields, Legion::Logging::Helper.current_log_method]
        end
      end
    end

    it 'preserves native log correlation across workers without adding IDs to the Ingress payload' do
      conversation = +'thread-21'
      exchange = +'exchange-8'
      submit(conversation_id: conversation, exchange_id: exchange)
      conversation.replace('new-thread')
      exchange.replace('new-exchange')
      expect(Thread.new(&queue.fetch(0)).join(4)&.value).to include(status: :learned)
      expect(events.map(&:first)).to eq(%i[debug info info])
      events.each do |_, message, fields|
        expect(fields).to include(conv_id: 'thread-21', exchange_id: 'exchange-8')
        expect(message).not_to include('thread-21', 'exchange-8')
      end
      expect(Legion::Ingress).to have_received(:run).with(
        runner_class: runner, function: 'interpret', source: 'lex-agentic-learning', principal: principal,
        payload: { args: { operation_id: a_string_matching(/\A[0-9a-f]{64}\z/) } },
        generate_task: true, check_subtask: false
      ).once
    end

    it 'reports a processed turn without new evidence as interpreted and keeps the receipt bounded' do
      callback = -> { { success: true, status: :interpreted, content: 'private input', evidence: [] } }
      expect(submit(operation: callback, conversation_id: 'thread-8', exchange_id: 'exchange-3')).to eq(success: true, status: :queued)
      expect(queue.first.call).to eq(success: true, status: :interpreted)
      expect(events.map(&:first)).to eq(%i[debug info info])
      expect(events.last[2]).to include(status: :interpreted, task_id: 71, conv_id: 'thread-8', exchange_id: 'exchange-3')
      expect(events.inspect).not_to include('private input', 'status=learned')
      expect(releases).to be_empty
    end

    it 'retains correlation on refusals and leaves absent fields to the caller context' do
      allow(Legion::Dispatch).to receive(:submit).and_return(false)
      submit(conversation_id: 'thread-22')
      expect(events.last).to include(:warn, hash_including(conv_id: 'thread-22', reason: :rejected))
      expect(events.last[2]).not_to have_key(:exchange_id)
      submit(exchange_id: 'exchange-9')
      expect(events.last[2]).to include(exchange_id: 'exchange-9')
      expect(events.last[2]).not_to have_key(:conv_id)
      submit
      expect(events.last[2]).to eq(reason: :rejected)
    end

    it 'reports monotonic queue and execution time with task context and only a bounded outcome' do
      reference = 'e' * 64
      allow(SecureRandom).to receive(:hex).with(32).and_return(reference)
      now = 50.0
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
      submit(operation: lambda {
        now += 0.25
        { success: true, status: :learned, content: 'private input', identity: 'private reader' }
      })
      now += 0.125
      described_class.with_log_context(:interpret) { queue.first.call }
      expect(events.map(&:first)).to eq(%i[debug info info])
      expect(events[0][1]).to include('pending=1', 'capacity=16')
      expect(events[1]).to include(hash_including(task_id: 71, queue_ms: 125.0), 'interpret')
      expect(events[2]).to include(hash_including(task_id: 71, status: :learned, duration_ms: 250.0), 'interpret')
      expect(events.inspect).not_to include(reference, 'private input', 'private reader', principal.id)
    end

    it 'reports one failure and propagates the original error without logging its message' do
      failure = NoMethodError.new('private failure text')
      submit(operation: -> { raise failure })
      expect { queue.first.call }.to raise_error(NoMethodError) { |error| expect(error).to equal(failure) }
      expect(events.map(&:first)).to eq(%i[debug info warn])
      expect(events.last[2]).to include(status: :failed, duration_ms: a_kind_of(Numeric))
      expect(events.inspect).not_to include('private failure text')
    end

    it 'warns once for capacity, denial, expiry, rejection and unavailability' do
      learning[:turn_jobs] = { max_pending: 1, queue_timeout: 1 }
      now = 20.0
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_MONOTONIC) { now }
      submit
      submit
      allow(Legion::Ingress).to receive(:run).and_return(success: false, status: 'task.blocked', error: 'private denial')
      queue.first.call
      submit
      now += 2
      queue.last.call
      allow(Legion::Dispatch).to receive(:submit).and_return(false)
      submit
      allow(handle).to receive(:dispatchable?).and_return(false)
      submit
      warnings = events.select { |row| row.first == :warn }
      expect(warnings.map { |row| row[2][:reason] }).to eq(%i[full ingress_denied expired rejected unavailable])
      expect(events.inspect).not_to include('private denial')
      expect(calls).to be_empty
    end
  end

  it 'accepts only explicit learning receipts and known failures' do
    invalid_flags = [false, nil, 1, 'true']
    %i[learned interpreted].each do |status|
      invalid_flags.each do |success|
        submit(operation: -> { { success: success, status: status } })
        expect(queue.last.call).to eq(success: false, status: :failed)
      end
      submit(operation: -> { { success: true, status: status.to_s } })
      expect(queue.last.call).to eq(success: false, status: :failed)
    end
    %i[stale deferred unavailable failed cancelled].each do |status|
      submit(operation: -> { { success: false, status: status, reason: 'private' } })
      expect(queue.last.call).to eq(success: false, status: status)
    end
    [nil, true, { status: :learned }, { success: true, status: :stale }, { success: false, status: 'private' }].each do |result|
      submit(operation: -> { result })
      expect(queue.last.call).to eq(success: false, status: :failed)
    end
  end
end
