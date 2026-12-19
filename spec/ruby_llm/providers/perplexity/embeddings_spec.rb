# frozen_string_literal: true

require 'spec_helper'

RSpec.describe RubyLLM::Providers::Perplexity::Embeddings do
  let(:config) do
    RubyLLM::Configuration.new.tap { |configuration| configuration.perplexity_api_key = 'test' }
  end
  let(:provider) { RubyLLM::Providers::Perplexity.new(config) }
  let(:protocol) do
    RubyLLM::Providers::Perplexity.protocols.fetch(:chat_completions).allocate.tap do |instance|
      instance.instance_variable_set(:@provider, provider)
    end
  end

  describe '#parse_embedding_response' do
    [
      [{ 'error' => { 'message' => 'upstream busy', 'code' => 'rate_limit_exceeded' } }, RubyLLM::RateLimitError,
       /upstream busy/],
      [{ 'error' => 'overloaded' }, RubyLLM::ServerError, /overloaded/],
      [{ 'usage' => {} }, RubyLLM::Error, /The provider returned no embeddings/]
    ].each do |body, error, message|
      it "reports #{body.inspect} before decoding vectors" do
        response = instance_double(Faraday::Response, body:)

        expect do
          protocol.send(:parse_embedding_response, response, model: 'pplx-embed-v1-0.6b', text: 'Ruby')
        end.to raise_error(error, message)
      end
    end

    it 'pairs each vector with the input its row index names' do
      body = {
        'data' => [
          { 'index' => 1, 'embedding' => Base64.strict_encode64([2, -2].pack('c*')) },
          { 'index' => 0, 'embedding' => Base64.strict_encode64([1, -1].pack('c*')) }
        ],
        'usage' => { 'prompt_tokens' => 8 }
      }

      embedding = protocol.send(:parse_embedding_response, Struct.new(:body).new(body),
                                model: 'pplx-embed-v1-0.6b', text: %w[Ruby Python])

      expect(embedding.vectors).to eq([[1, -1], [2, -2]])
    end
  end
end
