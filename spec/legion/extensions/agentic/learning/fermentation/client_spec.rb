# frozen_string_literal: true

RSpec.describe Legion::Extensions::Agentic::Learning::Fermentation::Client do
  subject(:client) { described_class.new }

  it 'responds to runner methods' do
    expect(client).to respond_to(:create_substrate, :ferment, :catalyze, :fermentation_status)
  end

  it 'runs a full fermentation lifecycle' do
    result = client.create_substrate(substrate_type: :raw_idea, domain: :cognitive, content: 'test')
    sub_id = result[:substrate][:id]

    client.catalyze(substrate_id: sub_id, catalyst_type: :analogy)
    10.times { client.ferment(substrate_id: sub_id) }

    status = client.fermentation_status
    expect(status[:total_substrates]).to eq(1)
    expect(status[:success]).to be true
  end

  it 'reports a creation and declines an invalid type without logging substrate content' do
    messages = []
    allow(client.log).to receive(:info) { |message| messages << message }
    allow(client.log).to receive(:warn) { |message| messages << message }
    client.create_substrate(substrate_type: :raw_idea, domain: :cognitive, content: 'private note')
    expect(client.create_substrate(substrate_type: :unknown, domain: :cognitive)).to include(success: false)
    expect(messages.first).to include('stage=inoculation', 'duration_ms=')
    expect(messages.last).to include('reason=invalid_type')
    expect(messages.inspect).not_to include('private note')
  end

  it 'lists ripe substrates' do
    result = client.create_substrate(substrate_type: :raw_idea, domain: :cognitive, potency: 0.8)
    sub_id = result[:substrate][:id]
    15.times { client.ferment(substrate_id: sub_id, rate: 0.05) }
    ripe = client.list_ripe
    expect(ripe[:success]).to be true
  end

  it 'ferments all substrates' do
    client.create_substrate(substrate_type: :raw_idea, domain: :cognitive)
    client.create_substrate(substrate_type: :raw_idea, domain: :emotional)
    result = client.ferment_all
    expect(result[:success]).to be true
  end
end
