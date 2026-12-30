# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::Curiosity::Runners::Curiosity do
  let(:client) { Legion::Extensions::Agentic::Learning::Curiosity::Client.new }

  def with_curiosity(value, &)
    Legion::Settings.with_overlay(extensions: { agentic: { learning: { curiosity: value } } }, &)
  end

  describe 'live queue settings' do
    it 'uses the same capacity for admission, intensity and the agenda in both hosts' do
      [client, Object.new.extend(described_class)].each do |receiver|
        weights = { fullness: 1, salience: 0, explorable: 0 }
        with_curiosity(max_wonders: 2, intensity_weights: weights) do
          receiver.generate_wonder(question: 'Low', salience: 0)
          expect(receiver.curiosity_intensity[:intensity]).to eq(0.5)
          receiver.generate_wonder(question: 'High', salience: 1)
          receiver.generate_wonder(question: 'Next', salience: 0.8)
          expect(receiver.curiosity_intensity).to include(intensity: 1.0, active_wonders: 2)
          expect(receiver.form_agenda[:agenda].map { |item| item[:summary] }).to eq(%w[High Next])
        end
        expect(receiver.curiosity_intensity[:intensity]).to be < 1.0
      end
    end

    it 'applies lower capacity only on insertion and preserves resolved questions' do
      closed = client.generate_wonder(question: 'Complete')
      client.resolve_wonder(wonder_id: closed[:wonder_id], resolution: 'Measured')
      4.times { |i| client.generate_wonder(question: "Open #{i}", salience: i.fdiv(4)) }
      with_curiosity(max_wonders: 2) do
        expect(client.form_agenda[:agenda].size).to eq(2)
        expect(client.wonder_stats[:active]).to eq(4)
        client.generate_wonder(question: 'Newest')
        expect(client.top_wonders[:wonders].map { |item| item[:question] }).to eq(['Open 3', 'Newest'])
        expect(client.wonder_stats).to include(active: 2, resolved: 1)
      end
    end

    it 'keeps report, detection and agenda limits independent and honors explicit report arguments' do
      3.times { |i| client.generate_wonder(question: "Question #{i}") }
      with_curiosity(report_limit: 1, detection_limit: 0, agenda_limit: 2) do
        expect(client.wonder_store.top.size).to eq(1)
        expect(client.wonder_store.top_balanced.size).to eq(1)
        expect(client.top_wonders[:wonders].size).to eq(1)
        expect(client.top_wonders(limit: 3)[:wonders].size).to eq(3)
        expect(client.detect_gaps[:top_wonders]).to be_empty
        expect(client.form_agenda[:agenda].size).to eq(2)
      end
      expect(client.detect_gaps[:top_wonders].size).to eq(3)
    end

    it 'can turn off the domain penalty without changing the queue' do
      2.times { |i| client.generate_wonder(question: "Topic #{i}", domain: :a, salience: 1) }
      client.generate_wonder(question: 'Other', domain: :b, salience: 0.8)
      expect(client.top_wonders[:wonders].first[:domain]).to eq(:b)
      with_curiosity(domain_balance_factor: 0) { expect(client.top_wonders[:wonders].first[:domain]).to eq(:a) }
      expect(client.top_wonders[:wonders].first[:domain]).to eq(:b)
    end

    it 'rejects invalid inputs before adding or pruning a question' do
      [[:max_wonders, 0], [:max_wonders, 1.5], [:detection_limit, -1], [:domain_balance_factor, false],
       [:intensity_weights, { salience: 1 }], [:intensity_weights, { fullness: Float::NAN }]].each do |key, value|
        with_curiosity(key => value) do
          expect { client.detect_gaps(prior_results: { memory_retrieval: { traces: [] } }) }.to raise_error(ArgumentError, /#{key}/)
        end
      end
      expect(client.wonder_stats).to include(total_generated: 0, active: 0)
    end
  end

  describe '#detect_gaps' do
    it 'preserves independent support for equal questions without lending it to unsupported wonders' do
      first = client.generate_wonder(question: 'Could it reset itself?', domain: :mechanisms, salience: 0.9,
                                     source_trace_ids: %w[trace-17 trace-4])
      second = client.generate_wonder(question: first[:question], domain: :mechanisms, salience: 0.7, source_trace_ids: ['trace-9'])
      unsupported = client.generate_wonder(question: 'What else could change?', domain: :mechanisms)
      result = client.detect_gaps
      expect(result).to include(gaps_detected: 0, wonders_created: 0, active_count: 3)
      expect(result[:top_wonders]).to eq([
                                           first.slice(:wonder_id, :question, :domain, :source_trace_ids).merge(score: 0.74),
                                           second.slice(:wonder_id, :question, :domain, :source_trace_ids).merge(score: 0.62),
                                           unsupported.slice(:wonder_id, :question, :domain, :source_trace_ids).merge(score: 0.5)
                                         ])
      result[:top_wonders].first[:source_trace_ids] << 'unrelated-trace'
      expect(client.wonder_store.get(first[:wonder_id])[:source_trace_ids]).to eq(%w[trace-17 trace-4])
    end

    it 'reuses the active count from the report for diagnostics' do
      allow(client).to receive(:compute_intensity).and_return(0.0)
      expect(client.wonder_store).to receive(:active_count).once.and_call_original
      expect(client.detect_gaps[:active_count]).to eq(0)
    end

    it 'returns gap detection results' do
      result = client.detect_gaps(prior_results: {})
      expect(result[:gaps_detected]).to eq(0)
      expect(result[:wonders_created]).to eq(0)
      expect(result[:curiosity_intensity]).to eq(0.0)
    end

    it 'creates wonders from detected gaps' do
      prior = {
        memory_retrieval:  { traces: [], domain: :unknown_domain },
        prediction_engine: { confidence: 0.2, domain: :uncertain_domain }
      }
      result = client.detect_gaps(prior_results: prior)
      expect(result[:gaps_detected]).to be >= 2
      expect(result[:wonders_created]).to be >= 1
      expect(result[:curiosity_intensity]).to be > 0.0
    end

    it 'does not create duplicate wonders' do
      prior = {
        memory_retrieval: { traces: [], domain: :repeated }
      }
      client.detect_gaps(prior_results: prior)
      result = client.detect_gaps(prior_results: prior)
      expect(result[:wonders_created]).to eq(0)
    end
  end

  describe '#generate_wonder' do
    it 'does not recount active questions after checking admission capacity' do
      expect(client.wonder_store).to receive(:active_count).at_most(:once).and_call_original
      client.generate_wonder(question: 'What changed?')
    end

    it 'manually creates a wonder' do
      wonder = client.generate_wonder(
        question: 'How does Consul ACL work?',
        domain:   :consul,
        gap_type: :unknown
      )
      expect(wonder[:wonder_id]).to be_a(String)
      expect(wonder[:question]).to eq('How does Consul ACL work?')
      expect(wonder[:domain]).to eq(:consul)
    end
  end

  describe '#explore_wonder' do
    let(:wonder) do
      client.generate_wonder(question: 'test?', domain: :test)
    end

    it 'marks a wonder as being explored' do
      result = client.explore_wonder(wonder_id: wonder[:wonder_id])
      expect(result[:exploring]).to be true
      expect(result[:attempt]).to eq(1)
    end

    it 'returns error for unknown wonder' do
      result = client.explore_wonder(wonder_id: 'nonexistent')
      expect(result[:error]).to eq(:not_found)
    end

    it 'returns error for resolved wonder' do
      client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'done')
      result = client.explore_wonder(wonder_id: wonder[:wonder_id])
      expect(result[:error]).to eq(:already_resolved)
    end
  end

  describe '#resolve_wonder' do
    let(:wonder) do
      client.generate_wonder(question: 'test?', domain: :test, information_gain: 0.7)
    end

    it 'uses configured gain only when omitted and honors a zero multiplier' do
      with_curiosity(default_actual_gain: 0.25, reward_multiplier: 2) do
        expect(client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'Measured')).to include(actual_gain: 0.25, reward: 0.5)
      end
      next_wonder = client.generate_wonder(question: 'Next')
      with_curiosity(default_actual_gain: 0.25, reward_multiplier: 0) do
        result = client.resolve_wonder(wonder_id: next_wonder[:wonder_id], resolution: 'Another', actual_gain: 0.8)
        expect(result).to include(actual_gain: 0.8, reward: 0)
      end
    end

    it 'leaves the question open when reward settings are invalid' do
      [{ reward_multiplier: -1 }, { reward_multiplier: Float::INFINITY }, { default_actual_gain: nil },
       { reward_multiplier: Float::MAX, default_actual_gain: 2 }].each do |policy|
        with_curiosity(policy) do
          expect { client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'Measured') }.to raise_error(ArgumentError, /curiosity/)
        end
      end
      expect(client.wonder_stats).to include(active: 1, resolved: 0)
    end

    it 'resolves with reward calculation' do
      result = client.resolve_wonder(
        wonder_id:   wonder[:wonder_id],
        resolution:  'Found the answer in the docs',
        actual_gain: 0.8
      )
      expect(result[:resolved]).to be true
      expect(result[:actual_gain]).to eq(0.8)
      expect(result[:expected_gain]).to eq(0.7)
      expect(result[:reward]).to eq(0.8 * 1.5)
    end

    it 'returns error for unknown wonder' do
      result = client.resolve_wonder(wonder_id: 'nope', resolution: 'x')
      expect(result[:error]).to eq(:not_found)
    end

    it 'returns error for already resolved wonder' do
      client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'first')
      result = client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'second')
      expect(result[:error]).to eq(:already_resolved)
    end
  end

  describe '#curiosity_intensity' do
    it 'returns 0.0 with no wonders' do
      result = client.curiosity_intensity
      expect(result[:intensity]).to eq(0.0)
    end

    it 'increases with more wonders' do
      5.times { |i| client.generate_wonder(question: "q#{i}?", domain: :test) }
      result = client.curiosity_intensity
      expect(result[:intensity]).to be > 0.0
      expect(result[:active_wonders]).to eq(5)
    end
  end

  describe '#top_wonders' do
    it 'returns top wonders by balanced score' do
      client.generate_wonder(question: 'high?', domain: :a, salience: 0.9)
      client.generate_wonder(question: 'low?', domain: :b, salience: 0.2)
      result = client.top_wonders(limit: 5)
      expect(result[:wonders].first[:question]).to eq('high?')
    end
  end

  describe '#form_agenda' do
    %i[debug fatal].each do |level|
      it "uses only the selected items for agenda diagnostics at #{level} level" do
        wonder = client.generate_wonder(question: 'What changed?')
        logger = Legion::Logging::TaggedLogger.new(segments: %w[learning curiosity], level: level)
        allow(client).to receive(:log).and_return(logger)
        store = client.wonder_store
        expect(store).not_to receive(:active_count)
        expect(store).not_to receive(:active_wonders)
        allow(store).to receive(:top_balanced).with(limit: 1).and_return([wonder])

        with_curiosity(agenda_limit: 0) { expect(client.form_agenda[:agenda]).to be_empty }
        expect(store).not_to have_received(:top_balanced)
        with_curiosity(agenda_limit: 1) { expect(client.form_agenda[:agenda].size).to eq(1) }
        expect(store).to have_received(:top_balanced).once
      end
    end

    it 'limits only the returned ranked items on both a hosted runner and a standalone client' do
      [Object.new.extend(described_class), client].each do |receiver|
        7.times { |i| receiver.generate_wonder(question: "test #{i}", domain: :release, salience: i.fdiv(10)) }
        original = receiver.form_agenda[:agenda]
        expect(original.length).to eq(5)
        with_curiosity(agenda_limit: 2) do
          expect(receiver.form_agenda(agenda_limit: 7)[:agenda]).to eq(original.first(2))
        end
        with_curiosity(agenda_limit: 0) { expect(receiver.form_agenda).to eq(agenda: [], source: :curiosity) }
        with_curiosity(agenda_limit: 7) { expect(receiver.form_agenda[:agenda].length).to eq(7) }
        expect(receiver.form_agenda[:agenda]).to eq(original)
        expect(receiver.wonder_stats[:active]).to eq(7)
      end
    end

    it 'rejects malformed live settings without consuming a question' do
      client.generate_wonder(question: 'What changed?', domain: :release)
      with_curiosity(false) { expect { client.form_agenda }.to raise_error(ArgumentError, /curiosity must be a hash/) }
      [nil, false, -1, 1.5, '2'].each do |limit|
        with_curiosity(agenda_limit: limit) { expect { client.form_agenda }.to raise_error(ArgumentError, /curiosity\.agenda_limit/) }
      end
      expect(client.form_agenda[:agenda].map { |item| item[:summary] }).to eq(['What changed?'])
    end

    it 'converts top wonders to agenda items' do
      client.generate_wonder(question: 'Why?', domain: :test)
      result = client.form_agenda
      expect(result[:agenda].size).to eq(1)
      expect(result[:agenda].first[:type]).to eq(:curious)
      expect(result[:agenda].first[:source]).to eq(:curiosity)
    end

    it 'returns empty agenda with no wonders' do
      result = client.form_agenda
      expect(result[:agenda]).to be_empty
    end
  end

  describe '#wonder_stats' do
    it 'returns comprehensive statistics' do
      client.generate_wonder(question: 'q1?', domain: :a)
      w = client.generate_wonder(question: 'q2?', domain: :b)
      client.resolve_wonder(wonder_id: w[:wonder_id], resolution: 'done')

      stats = client.wonder_stats
      expect(stats[:total_generated]).to eq(2)
      expect(stats[:active]).to eq(1)
      expect(stats[:resolved]).to eq(1)
      expect(stats[:resolution_rate]).to eq(0.5)
    end
  end

  describe '#decay_wonders' do
    it 'counts remaining questions once for both the message and result' do
      client.generate_wonder(question: 'What changed?')
      expect(client.wonder_store).to receive(:active_count).once.and_call_original
      expect(client.decay_wonders[:remaining]).to eq(1)
    end

    it 'prunes exhausted wonders' do
      client.generate_wonder(question: 'fading?', salience: 0.01)
      result = client.decay_wonders(hours_elapsed: 10.0)
      expect(result[:pruned]).to eq(1)
    end
  end

  describe 'scheduled decay' do
    let(:actor) { Legion::Extensions::Agentic::Learning::Curiosity::Actor::Decay.allocate }

    [300, 900, 37.5].each do |seconds|
      it "charges one elapsed hour across #{seconds} second wakeups" do
        wonder = client.generate_wonder(question: 'What changed?')
        policy = { agentic: { learning: { curiosity: { decay_interval: seconds } } } }
        Legion::Settings.with_overlay(extensions: policy) do
          (3600 / seconds).to_i.times { client.public_send(actor.runner_function, **actor.args) }
        end
        expect(client.wonder_store.get(wonder[:wonder_id])[:salience]).to be_within(1e-12).of(0.48)
      end
    end

    it 'preserves the standalone one-hour default and explicit partial hours' do
      wonder = client.generate_wonder(question: 'Inspect the release.')
      client.decay_wonders
      client.decay_wonders(hours_elapsed: 0.5)
      expect(client.wonder_store.get(wonder[:wonder_id])[:salience]).to be_within(1e-12).of(0.47)
    end

    it 'retains the interval that started this timer until the actor is replaced' do
      current = Legion::Extensions::Agentic::Learning::Curiosity::Actor::Decay.new
      replacement = { agentic: { learning: { curiosity: { decay_interval: 3600 } } } }
      Legion::Settings.with_overlay(extensions: replacement) do
        expect(current.args[:hours_elapsed]).to eq(300.fdiv(3600))
        expect(Legion::Extensions::Agentic::Learning::Curiosity::Actor::Decay.new.args[:hours_elapsed]).to eq(1.0)
      end
    end
  end

  describe '#self_inquire' do
    let(:events) { [] }
    let(:request) { { role: :assistant, content: '   An unverified hypothesis.   ' } }
    let(:response) { answer(message: request) }
    let(:replies) { [response] }
    let(:recorded) { [] }
    let(:writer) { { success: true, mode: :local, id: 17 } }
    let(:question) { '¿Qué cambió?' }
    let!(:wonder) { client.generate_wonder(question: question, domain: :curiosity) }

    def answer(message: request, stop: { reason: :end_turn }, tools: [])
      Legion::LLM::Inference::Response.new(message: message, stop: stop, tools: tools)
    end

    before do
      # Learning also runs without the optional LLM and host gems. The fixture
      # exposes the same typed result and helper interface used by the host.
      stub_const('Legion::LLM::Inference::Response', Data.define(:message, :stop, :tools))
      sent = events
      pending = replies
      writes = recorded
      acknowledgement = writer
      stub_const('Legion::LLM::Helper', Module.new do
        define_method(:llm_connected?) { true }
        define_method(:llm_chat) do |**options|
          sent << [:chat, options]
          current = pending.shift
          raise current if current.is_a?(Exception)

          current.is_a?(Proc) ? current.call : current
        end
      end)
      stub_const('Legion::Extensions::Helpers::Knowledge', Module.new do
        define_method(:knowledge_local_connected?) { true }
        define_method(:ingest_knowledge) do |content, **options|
          writes << options.merge(content: content)
          acknowledgement
        end
      end)
      allow(client.log).to receive(:unknown) { |line| events << [:unknown, line] }
    end

    it 'marks a completed native assistant turn once, with service attribution and no route pins' do
      expect(client.self_inquire).to include(success: true, inquired: 1,
                                             results: [include(resolved: true, insight: 'An unverified hypothesis.', source: :llm, apollo: :stored)])
      expect(client.self_inquire).to eq(inquired: 0, reason: :no_explorable_wonders)
      expect(events.map(&:first)).to eq(%i[unknown chat])
      options = events.last.last
      expect(options).to include(message: a_string_including(question), tools: [], tool_choice: { mode: :none }, debate: false)
      expect(options.keys & %i[provider instance tier model]).to be_empty
      expect(options[:caller]).to include(extension: 'lex-agentic-learning', operation: 'curiosity', phase: 'self_inquiry',
                                          requested_by: { identity: 'gaia:mind', type: :service, credential: :internal })
      expect(events.first.last).to include('action=gaia_llm_call', "input_bytes=#{options[:message].bytesize}",
                                           "wonder_id=#{wonder[:wonder_id]} attempt=1")
      expect(client.wonder_store.get(wonder[:wonder_id])).to include(resolved: true, actual_gain: nil, resolution_source: :llm)
    end

    it 'keeps an inference local and private without borrowing the process identity' do
      stub_const('Legion::Identity::Process', Module.new)
      expect(Legion::Identity::Process).not_to receive(:identity_hash)
      client.self_inquire
      expect(recorded).to contain_exactly(include(scope: :local, access_scope: 'private', is_inference: true,
                                                  source_agent: 'lex-agentic-learning', source_channel: 'curiosity',
                                                  identity_principal_id: nil, identity_id: nil, identity_canonical_name: nil,
                                                  content: a_string_including('curiosity', 'An unverified hypothesis.')))
    end

    it 'keeps the wonder open without consuming an attempt on a standalone host' do
      hide_const('Legion::LLM::Helper')
      expect(client.self_inquire).to include(success: false, inquired: 0, reason: :llm_unavailable)
      expect(client.wonder_store.get(wonder[:wonder_id])).to include(attempts: 0, resolved: false)
      expect(events).to be_empty
      expect(recorded).to be_empty
    end

    it 'defers without spending an attempt for an incompatible chat helper' do
      stub_const('Legion::LLM::Helper', Module.new do
        define_method(:llm_connected?) { true }
        define_method(:llm_chat) { |_message, _caller: nil| raise 'must not be called' }
      end)

      expect(client.self_inquire).to include(success: false, inquired: 0, reason: :llm_helper_incompatible)
      expect(client.wonder_store.get(wonder[:wonder_id])).to include(attempts: 0, resolved: false)
      expect(events).to be_empty
    end

    it 'honors disabled inquiry and rejects malformed limits before dispatch' do
      policy = { agentic: { learning: { curiosity: { inquiry_limit: 0 } } } }
      Legion::Settings.with_overlay(extensions: policy) do
        expect(client.self_inquire).to include(inquired: 0)
      end
      expect { client.self_inquire(max_wonders: -1) }.to raise_error(ArgumentError, /inquiry limit/)
      policy[:agentic][:learning][:curiosity] = { insight_preview_chars: 0 }
      Legion::Settings.with_overlay(extensions: policy) do
        expect { client.self_inquire }.to raise_error(ArgumentError, /insight_preview_chars/)
      end
      expect(events).to be_empty
      expect(client.wonder_store.get(wonder[:wonder_id])).to include(attempts: 0, resolved: false)
    end

    it 'does not overwrite an independent resolution that arrived during the call' do
      replies.replace([lambda do
        client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'Measured the problem.')
        response
      end])
      expect(client.self_inquire).to include(success: false, results: [include(resolved: false, reason: :stale_wonder)])
      expect(client.wonder_store.get(wonder[:wonder_id])[:resolution]).to eq('Measured the problem.')
      expect(client.wonder_store.resolved_count).to eq(1)
      expect(recorded).to be_empty
    end

    it 'declines partial turns, tool calls, non-assistant messages and legacy payloads' do
      replies.replace([
                        answer(stop: { reason: :max_tokens }), answer(stop: { reason: :content_filter }), answer(stop: {}),
                        answer(tools: [{ id: 'pending' }]), answer(message: request.merge(role: :user)), answer(message: request.merge(content: ' ')),
                        answer(message: request.merge(content: "\xFF".dup.force_encoding('UTF-8'))),
                        { message: request, stop: { reason: :max_tokens } }, { content: 'not verified' }, 'old reply'
                      ])
      (replies.size - 1).times { |index| client.generate_wonder(question: "Which result #{index}?") }
      output = client.self_inquire(max_wonders: replies.size)
      expect(output).to include(success: false, inquired: 10)
      expect(output[:results]).to all(include(resolved: false, reason: :no_completed_text))
      expect(client.wonder_stats[:resolved]).to eq(0)
      expect(recorded).to be_empty
    end

    it 'propagates provider errors and leaves the original question open' do
      error = IOError.new('transport unavailable')
      replies.replace([error])
      expect { client.self_inquire }.to(raise_error { |raised| expect(raised).to equal(error) })
      expect(client.wonder_store.get(wonder[:wonder_id])).to include(resolved: false)
      expect(recorded).to be_empty
    end

    it 'preserves the complete answer locally when persistence is disabled' do
      config = { write_to_apollo: false, curiosity: { insight_preview_chars: 3 } }
      Legion::Settings.with_overlay(extensions: { agentic: { learning: config } }) do
        replies.replace([answer(stop: { reason: :stop_sequence })])
        expect(client.self_inquire[:results]).to contain_exactly(include(resolved: true, insight: 'An ', apollo: :disabled))
      end
      expect(client.wonder_store.get(wonder[:wonder_id])[:resolution]).to eq('An unverified hypothesis.')
      expect(recorded).to be_empty
    end

    it 'reports a missing local writer without calling global Apollo' do
      hide_const('Legion::Extensions::Helpers::Knowledge')
      stub_const('Legion::Apollo', Module.new)
      expect(Legion::Apollo).not_to receive(:ingest)
      expect(client.self_inquire[:results]).to contain_exactly(include(resolved: true, apollo: :unavailable))
    end

    context 'when a local write is rejected' do
      let(:writer) { { success: false, error: :declined } }

      it 'distinguishes the local answer from a durable write' do
        result = client.self_inquire
        expect(result).to include(success: false, results: [include(resolved: true, apollo: :failed)])
        expect(client.self_inquire).to include(inquired: 0)
        expect(recorded.size).to eq(1)
      end
    end
  end
end
