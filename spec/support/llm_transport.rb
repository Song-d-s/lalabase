# frozen_string_literal: true

# Keep the real SDKs, down to request serialisation. No socket may open on a bad route.
module LlmTransport
  attr_reader :llm_requests, :llm_headers

  def intercept_llm_transport(dimensions: 1536, redirect_to: nil)
    @llm_requests = []
    @llm_headers = []
    allow_any_instance_of(Net::HTTP).to receive(:connect)
    allow_any_instance_of(Net::HTTP).to receive(:transport_request) do |http, request, &block|
      body = JSON.parse(request.body || request.body_stream&.read || '{}')
      llm_requests << [request.method, http.address, request.path, body['model']]
      llm_headers << request.each_header.to_h
      if redirect_to && llm_requests.one?
        llm_response({}, status: "307 Temporary Redirect\r\nLocation: #{redirect_to}", &block)
      else
        llm_response(llm_payload(request.path, body, dimensions), &block)
      end
    end
  end

  private

  def llm_payload(path, body, dimensions)
    case path
    when %r{/embeddings\z}
      { data: Array(body['input']).each_index.map { |i| { index: i, embedding: Array.new(dimensions, 0.1) } },
        usage: { prompt_tokens: 3, total_tokens: 3 } }
    when %r{/messages\z}
      { id: 'm', type: 'message', role: 'assistant', content: [{ type: 'text', text: 'OK' }],
        stop_reason: 'end_turn', model: body['model'], usage: { input_tokens: 3, output_tokens: 1 } }
    when %r{/models\b}
      { data: [], has_more: false }
    else
      { choices: [{ message: { role: 'assistant', content: 'OK' }, finish_reason: 'stop' }],
        usage: { prompt_tokens: 3, completion_tokens: 1, total_tokens: 4 } }
    end
  end

  def llm_response(payload, status: '200 OK', content_type: 'application/json')
    body = content_type == 'application/json' ? JSON.generate(payload) : payload
    wire = "HTTP/1.1 #{status}\r\nContent-Type: #{content_type}\r\nContent-Length: #{body.bytesize}\r\n\r\n#{body}"
    socket = Net::BufferedIO.new(StringIO.new(wire))
    response = Net::HTTPResponse.read_new(socket)
    response.reading_body(socket, true) { yield response }
    response
  end
end
