# frozen_string_literal: true

describe Lograge::Formatters::Logfmt do
  let(:payload) do
    {
      custom: 'data',
      status: 200,
      method: 'GET',
      path: '/',
      controller: 'welcome',
      action: 'index'
    }
  end

  subject { described_class.new.call(payload) }

  it "includes the 'controller' key/value" do
    expect(subject).to include('controller=welcome')
  end

  it "includes the 'action' key/value" do
    expect(subject).to include('action=index')
  end

  it_behaves_like 'a key value formatter'

  context 'with simple values' do
    let(:payload) { { method: 'GET', path: '/', status: 200, ok: true } }

    it 'leaves them unquoted' do
      expect(subject).to eq('method=GET path=/ status=200 ok=true')
    end
  end

  context 'with a float value' do
    let(:payload) { { duration: 12.3456 } }

    it 'formats it with two decimals' do
      expect(subject).to eq('duration=12.35')
    end
  end

  context 'with a nil value' do
    let(:payload) { { error: nil } }

    it 'renders an empty value' do
      expect(subject).to eq('error=')
    end
  end

  context 'with an empty string' do
    let(:payload) { { custom: '' } }

    it 'quotes it' do
      expect(subject).to eq('custom=""')
    end
  end

  context 'with values containing spaces or equals signs' do
    let(:payload) { { a: 'hello world', b: 'x=y' } }

    it 'quotes them' do
      expect(subject).to eq('a="hello world" b="x=y"')
    end
  end

  context 'with quotes and backslashes' do
    let(:payload) { { error: 'Boom "bad" C:\\path' } }

    it 'escapes them' do
      expect(subject).to eq('error="Boom \\"bad\\" C:\\\\path"')
    end
  end

  context 'with control characters' do
    let(:payload) { { error: "a\r\nb\tc" } }

    it 'escapes line breaks and leaves other control characters as-is' do
      expect(subject).to eq("error=\"a\\r\\nb\tc\"")
    end
  end

  context 'with a nested hash' do
    let(:payload) { { params: { 'id' => '1' } } }

    it 'quotes it as a string' do
      expect(subject).to eq('params="{\"id\" => \"1\"}"')
    end
  end
end
