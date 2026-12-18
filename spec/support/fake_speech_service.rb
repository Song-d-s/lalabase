# frozen_string_literal: true

require 'socket'
require 'websocket/driver'

# A service for live speech recognition on this machine: it speaks the protocol of
# Mistral over a real WebSocket, so the connection, the threads and the limits of
# a dictation are tested against a socket and not against a double. It recognises
# nothing: the words it answers with are what the example tells it.
#
#   service = FakeSpeechService.new(words: ['Guten', ' Morgen'])
#   stub_const('Lalabase::Speech::MistralProtocol::ADDRESS', service.address)
#   ...
#   service.stop
#
# One word per piece of audio, in order; the rest after the end of the audio.
class FakeSpeechService
  # words:     what it hears, piece by piece
  # status:    an HTTP status it refuses the connection with
  # silent:    it opens and says nothing
  # hang_up_after: closes the socket after so many pieces of audio
  # error_after:   sends an error after so many pieces of audio
  # slow:          keeps every word until the audio has ended
  def initialize(words: [], status: nil, silent: false, hang_up_after: nil, error_after: nil, slow: false)
    @words = words.dup
    @slow = slow
    @status = status
    @silent = silent
    @hang_up_after = hang_up_after
    @error_after = error_after
    @messages = Queue.new
    @requests = Queue.new
    @server = TCPServer.new('127.0.0.1', 0)
    @threads = [Thread.new { accept_all }]
  end

  def address
    "ws://127.0.0.1:#{@server.addr[1]}/v1/audio/transcriptions/realtime"
  end

  # Every message it got, parsed, oldest first.
  def messages
    Array.new(@messages.size) { @messages.pop }.each { |message| seen << message }
    seen
  end

  # The audio it got, put together again.
  def audio
    messages.select { |message| message['type'] == 'input_audio.append' }
            .map { |message| Base64.strict_decode64(message['audio']) }.join
  end

  # The headers and the path of every connection.
  def requests
    Array.new(@requests.size) { @requests.pop }.each { |request| seen_requests << request }
    seen_requests
  end

  def stop
    @server.close
    @threads.each { |thread| thread.kill.join }
  end

  # The socket of one connection as websocket-driver wants it.
  Client = Struct.new(:socket, :env) do
    def write(data)
      socket.write(data)
    rescue IOError, SystemCallError
      nil
    end
  end

  private

  def seen
    @seen ||= []
  end

  def seen_requests
    @seen_requests ||= []
  end

  def accept_all
    loop do
      socket = @server.accept
      @threads << Thread.new { serve(socket) }
    end
  rescue IOError, SystemCallError
    nil
  end

  def serve(socket)
    return refuse(socket) if @status

    pieces = 0
    driver = WebSocket::Driver.server(Client.new(socket))
    driver.on(:connect) do
      @requests << { path: driver.env.values_at('PATH_INFO', 'QUERY_STRING').join('?'), authorization: driver.env['HTTP_AUTHORIZATION'] }
      driver.start
      say(driver, type: 'session.created') unless @silent
    end
    driver.on(:message) do |event|
      message = JSON.parse(event.data)
      @messages << message
      pieces += 1 if message['type'] == 'input_audio.append'
      answer(driver, message, pieces, socket)
    end
    driver.on(:close) { socket.close }
    loop { driver.parse(socket.readpartial(16_384)) }
  rescue IOError, SystemCallError
    nil
  end

  def answer(driver, message, pieces, socket)
    case message['type']
    when 'session.update' then say(driver, type: 'session.updated')
    when 'input_audio.append'
      return socket.close if pieces == @hang_up_after
      return say(driver, type: 'error', error: { code: 'overloaded', message: 'what was said' }) if pieces == @error_after

      word = @words.shift unless @slow
      say(driver, type: 'transcription.text.delta', text: word) if word
    when 'input_audio.end'
      @words.shift(@words.size).each { |word| say(driver, type: 'transcription.text.delta', text: word) }
      say(driver, type: 'transcription.done', text: 'all of it')
    end
  end

  def say(driver, **message)
    driver.text(message.to_json)
  end

  def refuse(socket)
    socket.readpartial(16_384)
    body = 'no entry'
    socket.write("HTTP/1.1 #{@status} Refused\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
    socket.close
  end
end
