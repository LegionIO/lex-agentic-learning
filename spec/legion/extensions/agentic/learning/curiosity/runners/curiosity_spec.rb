# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::Curiosity::Runners::Curiosity do
  let(:client) { Legion::Extensions::Agentic::Learning::Curiosity::Client.new }

  describe '#detect_gaps' do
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

    it 'resolves with reward calculation' do
      result = client.resolve_wonder(
        wonder_id:   wonder[:wonder_id],
        resolution:  'Found the answer in the docs',
        actual_gain: 0.8
      )
      expect(result[:resolved]).to be true
      expect(result[:actual_gain]).to eq(0.8)
      expect(result[:expected_gain]).to eq(0.7)
      expect(result[:reward]).to eq(0.8 * Legion::Extensions::Agentic::Learning::Curiosity::Helpers::Constants::CURIOSITY_REWARD_MULTIPLIER)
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
    def with_curiosity(value, &)
      Legion::Settings.with_overlay(extensions: { agentic: { learning: { curiosity: value } } }, &)
    end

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

  describe '#self_inquire' do
    it 'announces each chat exactly once before dispatch and skips resolved questions' do
      hide_const('Legion::Apollo')
      llm = stub_const('Legion::LLM', Module.new)
      events = []
      allow(client.log).to receive(:unknown) { |line| events << [:unknown, line] }
      allow(llm).to receive(:chat) do |message:, caller:|
        events << [:chat, message, caller]
        { content: 'Useful insight' }
      end
      question = '¿Qué cambió?'
      wonder = client.generate_wonder(question: question, domain: :curiosity)
      expect(client.self_inquire[:inquired]).to eq(1)
      expect(client.self_inquire).to eq(inquired: 0, reason: :no_explorable_wonders)
      expect(events.map(&:first)).to eq(%i[unknown chat])
      _, prompt, caller = events.last
      expect(prompt).to include(question)
      expect(caller).to eq(extension: 'lex-agentic-learning', operation: 'curiosity', phase: 'self_inquiry')
      expect(events.first.last).to eq(
        "action=gaia_llm_call source=lex-agentic-learning operation=curiosity_self_inquiry api=chat input_bytes=#{prompt.bytesize} " \
        "wonder_id=#{wonder[:wonder_id]} attempt=1"
      )
    end
  end

  describe '#query_llm_for_wonder' do
    before do
      allow(client).to receive(:respond_to?).and_call_original
      allow(client).to receive(:respond_to?).with(:lex, true).and_return(false)
    end

    it 'uses Legion::LLM.chat response hashes for current legion-llm' do
      llm = Module.new do
        def self.chat(message:, **)
          raise 'missing prompt' if message.to_s.empty?

          { content: '  useful insight  ' }
        end
      end
      stub_const('Legion::LLM', llm)

      expect(client.send(:query_llm_for_wonder, 'why?', :curiosity)).to eq('useful insight')
    end

    it 'does not call legacy LLM paths when native chat succeeds' do
      allow(client).to receive(:respond_to?).with(:lex, true).and_return(true)
      expect(client).not_to receive(:lex)

      llm = Module.new do
        def self.chat(message:, **)
          raise 'missing prompt' if message.to_s.empty?

          { content: 'chat survived' }
        end
      end
      stub_const('Legion::LLM', llm)

      expect(client.send(:query_llm_for_wonder, 'why?', :curiosity)).to eq('chat survived')
    end

    it 'returns nil when native chat is unavailable' do
      llm = Module.new
      stub_const('Legion::LLM', llm)

      expect(client.log).not_to receive(:unknown)
      expect(client.send(:query_llm_for_wonder, 'why?', :curiosity)).to be_nil
    end
  end

  describe '#store_insight_in_apollo' do
    before do
      mock_apollo = Module.new do
        def self.started?
          true
        end

        def self.ingest(**)
          { success: true }
        end
      end
      stub_const('Legion::Apollo', mock_apollo)
    end

    it 'passes access_scope: private to Legion::Apollo.ingest' do
      allow(Legion::Apollo).to receive(:ingest).and_return({ success: true })
      client.send(:store_insight_in_apollo, 'How does Consul ACL work?', 'found it', 'consul')
      expect(Legion::Apollo).to have_received(:ingest).with(
        hash_including(access_scope: 'private')
      )
    end

    it 'includes the domain and question in the ingested content' do
      allow(Legion::Apollo).to receive(:ingest).and_return({ success: true })
      client.send(:store_insight_in_apollo, 'What is raft?', 'distributed consensus', 'distributed_systems')
      expect(Legion::Apollo).to have_received(:ingest).with(
        hash_including(
          content: a_string_including('distributed_systems'),
          tags:    array_including('gaia-self-inquiry', 'domain-distributed_systems')
        )
      )
    end

    it 'is a no-op when Legion::Apollo is not defined' do
      hide_const('Legion::Apollo')
      expect { client.send(:store_insight_in_apollo, 'q?', 'insight', 'test') }.not_to raise_error
    end

    it 'does not inject process identity as the owner' do
      stub_const('Legion::Identity::Process', Module.new do
        extend self

        define_method(:identity_hash) do
          { canonical_name: 'daemon', db_principal_id: 999, db_identity_id: 888 }
        end
      end)
      allow(Legion::Apollo).to receive(:ingest).and_return({ success: true })
      client.send(:store_insight_in_apollo, 'q?', 'insight', 'test')
      expect(Legion::Apollo).to have_received(:ingest).with(
        hash_including(identity_principal_id: nil)
      )
    end
  end
end
