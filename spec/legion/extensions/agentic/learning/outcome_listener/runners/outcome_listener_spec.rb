# frozen_string_literal: true

require 'legion/extensions/agentic/learning/outcome_listener/client'

RSpec.describe Legion::Extensions::Agentic::Learning::OutcomeListener::Runners::OutcomeListener do
  include_context 'isolated learning settings'

  let(:client) { Legion::Extensions::Agentic::Learning::OutcomeListener::Client.new }

  before { Legion::Extensions::Agentic::Learning::OutcomeListener::Client.reset! }

  let(:completed_payload) do
    {
      runner_class: 'Legion::Extensions::Http::Runners::Get',
      function:     'fetch',
      status:       'task.completed',
      source_agent: 'agent-1'
    }
  end

  let(:failed_payload) do
    {
      runner_class: 'Legion::Extensions::Consul::Runners::Kv',
      function:     'put',
      status:       'task.failed',
      source_agent: 'agent-2'
    }
  end

  describe '#process_outcome' do
    it 'reports technical failure as one learned outcome without logging the delivery envelope' do
      messages = []
      %i[debug info warn].each do |level|
        allow(described_class.log).to receive(level) { |message| messages << [level, message] }
      end
      payload = failed_payload.merge(message_id: 'opaque-operation', body: 'private input')
      expect(described_class.process_outcome(**payload)).to include(success: true, outcome: false)
      expect(described_class.process_outcome(**payload)).to include(skipped: true)
      outcomes = messages.filter_map { |level, message| message if level == :info }
      expect(outcomes.size).to eq(1)
      expect(outcomes.first).to include('task_success=false', 'duration_ms=')
      expect(messages.last).to eq([:debug, 'Outcome skipped reason=duplicate_outcome'])
      expect(messages.inspect).not_to include('opaque-operation', 'private input', failed_payload[:source_agent])
    end

    it 'exposes only the keyword-dispatched operation on the runner, with no settings or routing helpers' do
      expect(described_class.public_instance_methods(false)).to eq([:process_outcome])
      expect(described_class.instance_method(:process_outcome).parameters).to eq([%i[keyrest payload]])
      expect(described_class.process_outcome(**completed_payload, request_id: 'test')).to include(success: true)
    end

    it 'shares canonical event aliases across the client and runner and refuses conflicting identities before learning' do
      id = 'a' * 64
      expect(client.process_outcome(completed_payload, event_id: id)).to include(success: true)
      expect(described_class.process_outcome(**completed_payload, message_id: id)).to include(reason: :duplicate_outcome)
      expect(client.process_outcome(**completed_payload, message_id: id, event_id: 'b' * 64)).to include(reason: :conflicting_event_identity)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(1)
    end

    it 'refuses self-observation and malformed tracked metadata before updating any model' do
      payload = completed_payload.merge(source_agent: learning[:outcome_listener][:observer_source], message_id: 'a' * 64)
      expect(client.process_outcome(**payload, runner_class: "::#{described_class}", function: :process_outcome)).to include(reason: :self_observation)
      [{ task_reference: nil }, { outcome_code: 'validation_failed' }].each do |fields|
        expect(client.process_outcome(**payload, **fields)).to include(reason: :invalid_observation)
      end
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.processed_outcomes).to be_empty
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    end

    it 'returns success hash for completed task' do
      result = client.process_outcome(**completed_payload)
      expect(result[:success]).to be true
      expect(result[:domain]).to eq('http')
      expect(result[:outcome]).to be true
    end

    it 'returns success hash for failed task' do
      result = client.process_outcome(**failed_payload)
      expect(result[:success]).to be true
      expect(result[:domain]).to eq('consul')
      expect(result[:outcome]).to be false
    end

    it 'updates meta_learning model on completion' do
      result = client.process_outcome(**completed_payload)
      episode = result[:updates][:meta_learning]
      expect(episode[:success]).to be true
      expect(episode[:domain_name]).to eq('http')
    end

    it 'updates meta_learning model on failure' do
      result = client.process_outcome(**failed_payload)
      episode = result[:updates][:meta_learning]
      expect(episode[:success]).to be false
    end

    it 'updates learning_rate model' do
      result = client.process_outcome(**completed_payload)
      lr = result[:updates][:learning_rate]
      expect(lr[:success]).to be true
      expect(lr[:domain]).to eq(:http)
    end

    it 'skips scaffolding when no scaffold exists for domain' do
      result = client.process_outcome(**completed_payload)
      scaffolding = result[:updates][:scaffolding]
      expect(scaffolding[:skipped]).to be true
      expect(scaffolding[:reason]).to eq(:no_scaffold)
    end

    it 'updates scaffolding when scaffold exists for domain' do
      sc = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.scaffolding_client
      sc.create_scaffold(skill_name: 'http_requests', domain: 'http')
      result = client.process_outcome(**completed_payload)
      scaffolding = result[:updates][:scaffolding]
      expect(scaffolding[:success]).to be true
    end

    it 'uses payload complexity for scaffolding difficulty' do
      sc = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.scaffolding_client
      scaffold_result = sc.create_scaffold(skill_name: 'consul_kv', domain: 'consul')
      original_competence = scaffold_result[:scaffold][:competence]

      client.process_outcome(**failed_payload, complexity: 0.9)
      scaffolding_client = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.scaffolding_client
      scaffold = scaffolding_client.engine.by_domain(domain: 'consul').first
      expect(scaffold.competence).to be < original_competence
    end

    it 'creates domain in meta_learning on first encounter' do
      client.process_outcome(**completed_payload)
      meta = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client
      stats = meta.meta_learning_stats
      expect(stats[:domain_count]).to eq(1)
    end

    it 'reuses existing domain on subsequent outcomes' do
      client.process_outcome(**completed_payload)
      client.process_outcome(**completed_payload)
      meta = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client
      stats = meta.meta_learning_stats
      expect(stats[:domain_count]).to eq(1)
    end

    it 'accumulates proficiency across multiple successes' do
      3.times { client.process_outcome(**completed_payload) }
      meta = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client
      domain_id = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.domain_map['http']
      episodes = meta.send(:engine).domains[domain_id]
      expect(episodes.proficiency).to be > 0.0
    end

    it 'ignores missing outcomes without creating learning state' do
      result = client.process_outcome({})
      expect(result).to include(success: false, skipped: true, outcome: nil)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    end

    it 'consumes keyword-dispatched technical failures from the current runner' do
      result = client.process_outcome(**failed_payload, status: 'task.exception')
      expect(result).to include(success: true, outcome: false, evidence: :technical_execution)
      expect(result[:updates][:meta_learning]).to include(domain_name: 'consul', success: false)
    end

    it 'ignores nonterminal and unrecognized statuses without changing existing learning' do
      client.process_outcome(completed_payload)
      owner = Legion::Extensions::Agentic::Learning::OutcomeListener::Client
      before = owner.meta_client.learning_domain_ranking

      [nil, 'task.queued', 'transformer.succeeded', 'unexpected'].each do |status|
        result = client.process_outcome(**completed_payload, status: status)
        expect(result).to include(success: false, skipped: true, reason: :unrecognized_status, outcome: nil)
      end

      expect(owner.meta_client.learning_domain_ranking).to eq(before)
      expect(owner.meta_client.meta_learning_stats[:episode_count]).to eq(1)
    end

    it 'does not attribute context-free transport status updates to an unknown domain' do
      result = client.process_outcome(task_id: 42, status: 'task.completed')
      expect(result).to include(success: false, reason: :missing_task_context)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:domain_count]).to eq(0)
    end

    it 'does not reinforce a redelivered identified outcome twice across clients' do
      payload = completed_payload.merge(task_id: 42, message_id: 'delivery-1')
      client.process_outcome(**payload)
      other = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.new
      result = other.process_outcome(**payload)
      expect(result).to include(skipped: true, reason: :duplicate_outcome)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(1)
    end

    it 'reinforces concurrent redeliveries only once per shared state lifecycle' do
      owner = Legion::Extensions::Agentic::Learning::OutcomeListener::Client
      lock = owner.outcome_mutex
      payload = completed_payload.merge(message_id: 'concurrent-delivery')

      2.times do
        ready = Queue.new
        start = Queue.new
        workers = Array.new(8) do
          Thread.new do
            listener = owner.new
            ready << true
            start.pop
            listener.process_outcome(**payload)
          end
        end
        workers.size.times { ready.pop }
        workers.size.times { start << true }
        results = workers.map(&:value)

        expect(results.count { |result| result[:reason] == :duplicate_outcome }).to eq(7)
        expect(results).to all(include(success: true, outcome: true))
        expect(owner.meta_client.meta_learning_stats[:episode_count]).to eq(1)
        owner.reset!
        expect(owner.outcome_mutex).to equal(lock)
      end
    end

    it 'keeps different agents and a later terminal status distinct' do
      payload = completed_payload.merge(task_id: 42, message_id: 'delivery-1')
      client.process_outcome(**payload)
      client.process_outcome(**payload, source_agent: 'agent-2')
      client.process_outcome(**payload, status: 'task.exception', message_id: 'delivery-2')
      owner = Legion::Extensions::Agentic::Learning::OutcomeListener::Client
      domain = owner.meta_client.learning_domain_ranking[:ranking].first
      expect(domain).to include(successes: 2, failures: 1)
    end

    it 'does not treat repeated task IDs as delivery identities' do
      2.times { client.process_outcome(**completed_payload, task_id: 42) }
      owner = Legion::Extensions::Agentic::Learning::OutcomeListener::Client
      expect(owner.meta_client.meta_learning_stats[:episode_count]).to eq(2)
    end

    it 'updates the same scaffold decision when invoked as a framework runner module' do
      owner = Legion::Extensions::Agentic::Learning::OutcomeListener::Client
      scaffold = owner.scaffolding_client.create_scaffold(skill_name: 'http_requests', domain: 'http')
      id = scaffold[:scaffold][:id]
      before = owner.scaffolding_client.recommend_scaffolded_task(scaffold_id: id)
      runner = Module.new
      runner.extend(described_class)
      result = runner.process_outcome(**completed_payload)

      expect(result[:success]).to be true
      after = owner.scaffolding_client.recommend_scaffolded_task(scaffold_id: id)
      expect(after[:recommendation][:difficulty]).to be > before[:recommendation][:difficulty]
      expect(owner.meta_client.meta_learning_stats[:episode_count]).to eq(1)
    end

    it 'rejects missing, intermediate and unsupported statuses before updating any model' do
      [nil, 'task.queued', 'transformer.succeeded', 'task.started', 'unexpected'].each do |status|
        result = client.process_outcome(**completed_payload, status: status)
        expect(result).to include(success: false, skipped: true, outcome: nil, reason: :unrecognized_status)
      end
      expect(client.process_outcome).to include(skipped: true, outcome: nil)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.domain_map).to be_empty
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to be_zero
    end

    it 'rejects incomplete or malformed context even with a known status' do
      [completed_payload.except(:function), completed_payload.except(:runner_class),
       completed_payload.merge(function: 'private text'), completed_payload.merge(runner_class: ' ')].each do |input|
        expect(client.process_outcome(**input)).to include(skipped: true, reason: :missing_task_context)
      end
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.domain_map).to be_empty
    end

    it 'uses the shared models in framework keyword/module dispatch and grades exceptions as technical failures' do
      result = described_class.process_outcome(**failed_payload, status: 'task.exception')
      expect(result).to include(success: true, outcome: false, evidence: :technical_execution)
      expect(result[:updates][:meta_learning]).to include(domain_name: 'consul', success: false)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(1)
    end

    it 'reports partial model failures without turning them into human feedback' do
      rate = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.learning_rate_client
      allow(rate).to receive(:record_prediction).and_return({ error: 'unavailable' })
      expect(client.process_outcome(**completed_payload)).to include(success: false, outcome: true, evidence: :technical_execution)
    end

    it 'reports the original learning-rate failure without adding the task payload to diagnostics or results' do
      rate = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.learning_rate_client
      failure = IOError.new('prediction unavailable')
      allow(rate).to receive(:record_prediction).and_raise(failure)
      expect(client).to receive(:handle_exception).with(equal(failure), level: :warn, operation: :outcome_learning_rate)

      result = client.process_outcome(**completed_payload, result: { body: 'private task details' })
      expect(result[:success]).to be(false)
      expect(result[:updates][:learning_rate]).to eq(error: :learning_rate_failed)
      expect(result[:updates][:meta_learning]).to include(success: true)
      expect(Legion::JSON.dump(result)).not_to match(/private task details|prediction unavailable/)
    end

    it 'keeps separate model exceptions and their operations when multiple updates fail' do
      meta = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client
      scaffolding = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.scaffolding_client
      scaffolding.create_scaffold(skill_name: 'http_requests', domain: 'http')
      episode_failure = Errno::EIO.new('episode unavailable')
      scaffold_failure = IOError.new('scaffold unavailable')
      allow(meta).to receive(:record_learning_episode).and_raise(episode_failure)
      allow(scaffolding).to receive(:attempt_scaffolded_task).and_raise(scaffold_failure)
      expect(described_class).to receive(:handle_exception).with(equal(episode_failure), level: :warn, operation: :outcome_meta_learning)
      expect(described_class).to receive(:handle_exception).with(equal(scaffold_failure), level: :warn, operation: :outcome_scaffolding)

      result = described_class.process_outcome(**completed_payload)
      expect(result).to include(success: false, outcome: true)
      expect(result[:updates][:meta_learning]).to eq(error: :meta_learning_failed)
      expect(result[:updates][:scaffolding]).to eq(error: :scaffolding_failed)
      expect(result[:updates][:learning_rate]).to include(success: true)
    end

    it 'propagates programming errors from model updates' do
      rate = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.learning_rate_client
      expect(client).not_to receive(:handle_exception)
      [NoMethodError, ArgumentError, FrozenError].each do |error_class|
        allow(rate).to receive(:record_prediction).and_raise(error_class, 'invalid model call')
        expect { client.process_outcome(**completed_payload) }.to raise_error(error_class, 'invalid model call')
      end
    end

    it 'deduplicates by message and agent while allowing independent executions of one task' do
      payload = completed_payload.merge(task_id: 4, message_id: 'first')
      client.process_outcome(**payload)
      client.process_outcome(**payload, source_agent: 'agent-2')
      client.process_outcome(**payload, message_id: 'second', status: 'task.failed')
      2.times { client.process_outcome(**payload, message_id: nil) }
      ranking = Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.learning_domain_ranking[:ranking]
      expect(ranking.first).to include(successes: 4, failures: 1)
    end

    it 'bounds the replay index and keeps no lesson or task payload in it' do
      learning[:outcome_listener][:history_limit] = 2
      3.times { |id| client.process_outcome(**completed_payload, message_id: id, raw: 'sensitive') }
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.processed_outcomes.size).to eq(2)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.processed_outcomes.values.flat_map(&:keys)).not_to include(:updates)
      expect(client.process_outcome(**completed_payload, message_id: 0)[:skipped]).to be_nil
    end
  end

  describe 'listener settings' do
    let(:listener) { learning[:outcome_listener] }
    let(:owner) { Legion::Extensions::Agentic::Learning::OutcomeListener::Client }

    it 'skips disabled deliveries before model updates even when a payload tries to enable the listener' do
      listener[:enabled] = false
      input = completed_payload.merge(message_id: 'same', enabled: true, write_to_apollo: true)
      expect(client.process_outcome(**input)).to include(success: false, skipped: true, reason: :disabled)
      expect(described_class.process_outcome(**input)).to include(success: false, skipped: true, reason: :disabled)
      expect(owner.processed_outcomes).to be_empty
      expect(owner.meta_client.meta_learning_stats[:episode_count]).to eq(0)
      listener[:enabled] = true
      learning[:enabled] = false
      expect(client.process_outcome(**input)).to include(reason: :disabled)
      expect(owner.processed_outcomes).to be_empty
      learning[:enabled] = true
      expect(described_class.process_outcome(**input)).to include(success: true, outcome: true)
    end

    it 'reads a single set of model parameters for the duration of a delivery' do
      hide_const('Legion::Apollo')
      allow(owner.meta_client).to receive(:record_learning_episode).and_wrap_original do |method, **args|
        listener[:success_confidence] = 0.45
        method.call(**args)
      end
      expect(client.process_outcome(**completed_payload).dig(:updates, :lesson, :confidence)).to eq(0.7)
      expect(client.process_outcome(**completed_payload).dig(:updates, :lesson, :confidence)).to eq(0.45)
      expect(listener).not_to be_frozen
    end

    it 'shrinks the shared history immediately and still identifies recent duplicates' do
      4.times { |id| client.process_outcome(**completed_payload, message_id: id) }
      listener[:history_limit] = 2
      expect(described_class.process_outcome(**completed_payload, message_id: 3)).to include(skipped: true, reason: :duplicate_outcome)
      expect(owner.processed_outcomes.keys.map(&:last)).to eq(%w[2 3])
      expect(client.process_outcome(**completed_payload, message_id: 1)[:skipped]).to be_nil
      expect(owner.processed_outcomes.keys.map(&:last)).to eq(%w[3 1])
      expect(listener).to eq(Legion::Extensions::Agentic::Learning.default_settings[:outcome_listener].merge(history_limit: 2))
    end

    it 'reads current defaults per delivery and gives an explicit zero difficulty precedence' do
      scaffold = owner.scaffolding_client
      scaffold.create_scaffold(skill_name: 'http_requests', domain: 'http')
      allow(scaffold).to receive(:attempt_scaffolded_task).and_call_original
      listener[:default_difficulty] = 0.75
      client.process_outcome(**completed_payload)
      listener[:default_difficulty] = 0.25
      described_class.process_outcome(**completed_payload)
      client.process_outcome(**completed_payload, complexity: 0)
      [0.75, 0.25, 0.0].each do |expected|
        expect(scaffold).to have_received(:attempt_scaffolded_task).once.with(hash_including(difficulty: expected))
      end
    end

    it 'rejects an invalid observer source before mutating models or history' do
      [false, nil, '', 'bad source', 'x' * 129].each do |invalid|
        listener[:observer_source] = invalid
        expect { client.process_outcome(**completed_payload, message_id: 'same') }.to raise_error(ArgumentError, /observer_source/)
      end
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.processed_outcomes).to be_empty
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    end

    it 'rejects an invalid model policy before mutating a model or the shared delivery index' do
      [{ history_limit: 0 }, { history_limit: 1001 }, { history_limit: '2' }, { default_difficulty: -0.1 },
       { success_confidence: nil }, { failure_confidence: Float::INFINITY }, { default_difficulty: Float::NAN }].each do |invalid|
        listener.replace(Legion::Extensions::Agentic::Learning.default_settings[:outcome_listener].merge(invalid))
        expect { client.process_outcome(**completed_payload, message_id: 'same') }.to raise_error(ArgumentError, /outcome_listener\./)
      end
      expect(owner.processed_outcomes).to be_empty
      expect(owner.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    end

    it 'applies the current confidence settings before the lesson publication threshold' do
      hide_const('Legion::Apollo')
      listener.merge!(success_confidence: 0.9, failure_confidence: 0.2)
      expect(client.process_outcome(**completed_payload).dig(:updates, :lesson, :confidence)).to eq(0.9)
      expect(client.process_outcome(**failed_payload)[:updates]).not_to have_key(:lesson)
      listener[:failure_confidence] = 0.4
      expect(described_class.process_outcome(**failed_payload).dig(:updates, :lesson, :confidence)).to eq(0.4)
    end
  end

  describe '#write_apollo_lesson' do
    let(:local_store) { Module.new }

    before do
      stub_const('Legion::Apollo', Module.new)
      stub_const('Legion::Apollo::Helpers::GaiaState', Module.new)
      allow(Legion::Apollo::Helpers::GaiaState).to receive(:restricted?).and_return(false)
      stub_const('Legion::Apollo::Local', local_store)
    end

    it 'writes one private lesson with only the local writer loaded and no Apollo facade' do
      expect(Legion::Apollo).not_to respond_to(:local)
      allow(local_store).to receive(:ingest).and_return({ success: true })
      2.times do
        client.process_outcome(**completed_payload, message_id: 'm1', result: { body: 'private data' })
      end
      expect(local_store).to have_received(:ingest).once do |**payload|
        expect(payload).to include(scope: :local, access_scope: 'private', identity_principal_id: nil,
                                   identity_id: nil, identity_canonical_name: nil)
        expect(Legion::JSON.load(payload.fetch(:content))).to include(evidence: 'technical_execution')
        expect(payload[:content]).not_to include('private data')
      end
    end

    it 'retains the technical result without publication when only Apollo references are loaded' do
      expect(local_store).not_to respond_to(:ingest)
      messages = []
      logger = double('outcome listener logger')
      allow(logger).to receive(:debug) { |message| messages << message }
      allow(logger).to receive(:info)
      allow(described_class).to receive(:log).and_return(logger)

      result = client.process_outcome(**completed_payload, result: { body: 'private task details' })

      expect(result).to include(lesson_status: :unavailable)
      expect(result[:updates][:lesson]).to include(evidence: :technical_execution)
      expect(messages).to contain_exactly('Outcome lesson unavailable apollo_local_defined=true apollo_local_ingest=false')
    end

    it 'does not turn GAIA-private or ownerless activity into an ordinary lesson' do
      expect(local_store).not_to receive(:ingest)
      client.process_outcome(**completed_payload, source_channel: 'gaia')
      client.process_outcome(**completed_payload, gaia_private: true)
      client.process_outcome(**completed_payload, metadata: { 'gaia_private' => true })
      client.process_outcome(**completed_payload, context: { source_channel: 'GAIA' })
      client.process_outcome(**completed_payload.except(:source_agent))
    end

    it 'checks the original context against the Apollo policy before projection' do
      payload = completed_payload.merge(tags: ['partner:example'])
      expect(Legion::Apollo::Helpers::GaiaState).to receive(:restricted?).with(payload: payload).and_return(true)
      expect(local_store).not_to receive(:ingest)
      client.process_outcome(**payload)
    end

    it 'applies explicit opt-outs and the configured threshold in the gem settings' do
      expect(local_store).not_to receive(:ingest)
      learning[:write_to_apollo] = false
      expect(client.process_outcome(**completed_payload)[:updates]).not_to have_key(:lesson)
      learning[:write_to_apollo] = true
      learning[:min_lesson_severity] = 1.0
      expect(described_class.process_outcome(**completed_payload)[:updates]).not_to have_key(:lesson)
    end

    it 'refuses a delivery without model settings and never fills in fallback values' do
      failure = IOError.new('model settings unavailable')
      allow(Legion::Extensions::Agentic::Learning).to receive(:settings).and_raise(failure)
      expect(client).to receive(:handle_exception).with(equal(failure), level: :warn, operation: :outcome_lesson_policy)
      expect(local_store).not_to receive(:ingest)
      result = client.process_outcome(**completed_payload, message_id: 'm1')
      expect(result).to include(success: false, skipped: true, reason: :settings_unavailable)
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.processed_outcomes).to be_empty
      expect(Legion::Extensions::Agentic::Learning::OutcomeListener::Client.meta_client.meta_learning_stats[:episode_count]).to eq(0)
    end

    it 'reports the original policy failure and skips publication when publication settings cannot be read' do
      failure = IOError.new('policy unavailable')
      allow(learning).to receive(:[]).and_call_original
      allow(learning).to receive(:[]).with(:write_to_apollo).and_raise(failure)
      expect(client).to receive(:handle_exception).with(equal(failure), level: :warn, operation: :outcome_lesson_policy)
      expect(local_store).not_to receive(:ingest)

      result = client.process_outcome(**completed_payload, result: { body: 'private task details' })
      expect(result).to include(success: true, outcome: true)
      expect(result[:updates]).not_to have_key(:lesson)
      expect(Legion::JSON.dump(result)).not_to match(/private task details|policy unavailable/)
    end

    it 'fails closed when the minimum publication threshold cannot be read' do
      failure = Errno::EACCES.new('threshold unavailable')
      allow(learning).to receive(:[]).and_call_original
      allow(learning).to receive(:[]).with(:min_lesson_severity).and_raise(failure)
      expect(local_store).not_to receive(:ingest)
      expect(client).to receive(:handle_exception).with(equal(failure), level: :warn, operation: :outcome_lesson_policy)
      expect(client.process_outcome(**completed_payload)).to include(success: true, outcome: true)
    end

    it 'never replaces an explicitly invalid threshold with the default' do
      learning[:min_lesson_severity] = nil
      expect(local_store).not_to receive(:ingest)
      expect(client.process_outcome(**completed_payload)).to include(success: true, outcome: true)
    end

    it 'requires the visibility policy even when a local Apollo store is present' do
      hide_const('Legion::Apollo::Helpers::GaiaState')
      expect(local_store).not_to receive(:ingest)
      expect(client.process_outcome(**completed_payload)[:updates]).not_to have_key(:lesson)
    end

    it 'propagates a programming error in the visibility policy' do
      allow(Legion::Apollo::Helpers::GaiaState).to receive(:restricted?).and_raise(ArgumentError, 'bad keyword')
      expect { client.process_outcome(**completed_payload) }.to raise_error(ArgumentError, 'bad keyword')
    end

    it 'reports the original writer exception and backtrace while preserving the technical outcome' do
      failure = Errno::ENOSPC.new('writer unavailable')
      allow(local_store).to receive(:ingest) { raise failure }
      expect(client).to receive(:handle_exception).with(equal(failure), level: :warn, operation: :outcome_apollo_ingest) do |error|
        expect(error.backtrace.first).to include(File.basename(__FILE__))
      end

      result = client.process_outcome(**completed_payload, result: { body: 'private task details' })
      expect(result).to include(success: true, outcome: true)
      expect(result[:updates][:lesson]).to include(evidence: :technical_execution)
      expect(Legion::JSON.dump(result)).not_to match(/private task details|writer unavailable/)
    end

    it 'does not turn writer programming errors into publication warnings' do
      allow(local_store).to receive(:ingest).and_raise(ArgumentError, 'bad keyword')
      expect(client).not_to receive(:handle_exception)
      expect { client.process_outcome(**completed_payload) }.to raise_error(ArgumentError, 'bad keyword')
    end

    it 'passes private access scope to the local Apollo writer' do
      allow(local_store).to receive(:ingest).and_return({ success: true })
      client.process_outcome(**completed_payload)
      expect(local_store).to have_received(:ingest).with(
        hash_including(access_scope: 'private')
      )
    end

    it 'includes source_agent in the ingest call' do
      allow(local_store).to receive(:ingest).and_return({ success: true })
      client.process_outcome(**completed_payload, source_agent: 'agent-99')
      expect(local_store).to have_received(:ingest).with(
        hash_including(source_agent: 'agent-99')
      )
    end

    it 'tags the entry with task_outcome and domain' do
      allow(local_store).to receive(:ingest).and_return({ success: true })
      client.process_outcome(**completed_payload)
      expect(local_store).to have_received(:ingest).with(
        hash_including(tags: array_including('task_outcome', 'http'))
      )
    end

    it 'keeps a local-only technical result when the optional Apollo provider is absent' do
      hide_const('Legion::Apollo')
      expect(local_store).not_to receive(:ingest)
      messages = []
      logger = double('outcome listener logger')
      allow(logger).to receive(:debug) { |message| messages << message }
      allow(logger).to receive(:info)
      allow(described_class).to receive(:log).and_return(logger)

      result = client.process_outcome(**completed_payload, result: { body: 'private task details' })

      expect(result).to include(lesson_status: :unavailable)
      expect(result[:updates][:lesson]).to include(evidence: :technical_execution)
      expect(messages).to contain_exactly('Outcome lesson unavailable apollo_local_defined=false apollo_local_ingest=false')
      expect(client.process_outcome(**completed_payload, gaia_private: true)[:updates]).not_to have_key(:lesson)
    end

    it 'does not inject process identity as the owner' do
      stub_const('Legion::Identity::Process', Module.new do
        extend self

        define_method(:identity_hash) do
          { canonical_name: 'daemon', db_principal_id: 999, db_identity_id: 888 }
        end
      end)
      allow(local_store).to receive(:ingest).and_return({ success: true })
      client.process_outcome(**completed_payload)
      expect(local_store).to have_received(:ingest).with(
        hash_including(identity_principal_id: nil)
      )
    end
  end
end
