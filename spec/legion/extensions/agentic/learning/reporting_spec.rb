# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Agentic::Learning, 'report diagnostics' do
  {
    Legion::Extensions::Agentic::Learning::Chrysalis::Client          => {
      list_chrysalises: 'count=0', metamorphosis_status: 'transforming=0'
    },
    Legion::Extensions::Agentic::Learning::Curiosity::Client          => {
      wonder_stats: 'resolved=0', self_inquire: 'reason=no_explorable_wonders'
    },
    Legion::Extensions::Agentic::Learning::EpistemicCuriosity::Client => {
      curiosity_status: 'open=0'
    },
    Legion::Extensions::Agentic::Learning::Habit::Client              => {
      habit_stats: 'total=0'
    },
    Legion::Extensions::Agentic::Learning::LearningRate::Client       => {
      current_rate: 'accuracy=0', fastest_domains: 'returned=0', slowest_domains: 'returned=0',
      learning_rate_stats: 'domains=0'
    }
  }.each do |client_class, operations|
    operations.each do |operation, field|
      it "reports #{operation} once without logging a result object" do
        client = client_class.new
        expect(client.log).to receive(:debug).once.with(a_string_including(field))
        expect(client.public_send(operation)).to be_a(Hash)
      end
    end
  end

  it 'keeps the delegated resolution message and reports a duplicate without copying the question or answer' do
    client = Legion::Extensions::Agentic::Learning::Curiosity::Client.new
    wonder = client.generate_wonder(question: 'Private question?')
    messages = []
    allow(client.log).to receive(:info) { |message| messages << message }
    allow(client.log).to receive(:warn) { |message| messages << message }
    2.times { client.resolve_wonder(wonder_id: wonder[:wonder_id], resolution: 'Private answer') }
    expect(messages).to match([a_string_including('resolved gain='), a_string_including('reason=already_resolved')])
    expect(messages.inspect).not_to include('Private question', 'Private answer', wonder[:wonder_id])
  end
end
