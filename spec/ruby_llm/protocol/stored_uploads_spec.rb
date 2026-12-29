# frozen_string_literal: true

require 'spec_helper'

RSpec.describe RubyLLM::Protocol::StoredUploads do
  include_context 'with configured RubyLLM'

  let(:provider) { RubyLLM::Providers::OpenAI.new(RubyLLM.config) }
  let(:protocol) { RubyLLM::Protocols::Responses.new(provider) }

  before do
    described_class.files.clear
    described_class::DELETED.clear
  end

  it 'reuses a file uploaded again under the id of a deleted one' do
    id = 's3://my-bucket/report.pdf'
    first = RubyLLM::UploadedFile.new(id:, filename: 'report.pdf', provider: :openai)
    second = RubyLLM::UploadedFile.new(id:, filename: 'report.pdf', provider: :openai)
    attachment = RubyLLM::Attachment.new(StringIO.new('pdf bytes'), filename: 'report.pdf')
    allow(provider).to receive(:upload_file).and_return(first, second)

    expect(protocol.send(:provider_upload, attachment)).to eq(first)
    described_class.forget_file(provider, id)
    expect(protocol.send(:provider_upload, attachment)).to eq(second)
    expect(protocol.send(:provider_upload, attachment)).to eq(second)

    expect(provider).to have_received(:upload_file).twice
  end

  it 'replaces an expired cached file when a new upload has the same id' do
    id = 'gs://my-bucket/data.pdf'
    expired = RubyLLM::UploadedFile.new(id:, filename: 'data.pdf', provider: :openai, expires_at: Time.now - 60)
    fresh = RubyLLM::UploadedFile.new(id:, filename: 'data.pdf', provider: :openai, expires_at: Time.now + 3600)
    store = Class.new do
      attr_accessor :recorded

      def fetch(**) = recorded

      def store(upload, **)
        self.recorded = upload
      end
    end.new
    store.recorded = expired
    described_class.files.fetch([provider.slug, provider.account_identity, id]) { expired }

    expect(described_class.new(provider, store).fetch { fresh }).to eq(fresh)

    yielded = false
    reused = described_class.new(provider, store).fetch do
      yielded = true
      fresh
    end

    expect(yielded).to be(false)
    expect(reused).to eq(fresh)
  end
end
