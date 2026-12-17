# frozen_string_literal: true

require 'openssl'
require 'socket'
require 'websocket/driver'

# A WebSocket to a service for live speech recognition: one socket, read and
# written by the one thread that calls #run. Other threads hand their messages
# over with #push and end it with #stop.
#
# Entry point: run
module Lalabase
  module Speech
    # websocket-driver (Action Cable's own) speaks the protocol; this class owns
    # the socket under it. Every step has a deadline, so a service that does not
    # answer holds the thread for seconds and never for good.
    #
    # The address is always one of the constants of a protocol class: nothing an
    # organisation or an operator typed decides where this connects to. TLS
    # verifies the certificate and the name of the host. An instance that reaches
    # the internet through a proxy only has no live speech recognition: this
    # connects directly.
    #
    # An error says what went wrong by its class and, for a refused handshake, by
    # the status. It never carries a message of the service: that can repeat what
    # was said.
    class RealtimeConnection
      class Error < StandardError; end
      class Unreachable < Error; end
      class Dropped < Error; end

      # The service answered the handshake with something else than an open socket:
      # a wrong key (401), a model the key may not use, too many at once (429).
      class Refused < Error
        attr_reader :http_status

        def initialize(http_status:)
          @http_status = http_status
          super('the service refused the connection')
        end
      end

      CONNECT_SECONDS = 5
      WRITE_SECONDS = 5
      # How often the caller is asked whether to go on when nothing arrives.
      TICK_SECONDS = 0.25
      READ_BYTES = 16_384
      # The largest message taken from the service. The longest one is the whole
      # text of a dictation; the default of the driver is 64 MB.
      MAX_MESSAGE_BYTES = 1_048_576

      # websocket-driver reads the address of its socket from here.
      attr_reader :url

      def initialize(url:, headers: {})
        @url = url
        @headers = headers
        @outbox = Thread::Queue.new
        @wake_reader, @wake_writer = IO.pipe
        @stopping = false
      end

      # Connects and stays until #stop, or until the service closes. Yields every
      # message of the service as text, and nil about every TICK_SECONDS.
      # @raise [Unreachable, Refused, Dropped]
      def run(&)
        open_socket
        driver = start_driver(&)
        exchange(driver, &) until @stopping
        leave(driver)
      rescue SystemCallError, IOError, SocketError, OpenSSL::SSL::SSLError => e
        raise Dropped, "the connection broke (#{e.class})"
      ensure
        close_everything
      end

      # Hands a message over, from any thread.
      def push(message)
        @outbox << message
        wake
      end

      # Ends #run after what was pushed before, from any thread.
      def stop
        @stopping = true
        wake
      end

      # What the driver sends (its side of the socket).
      def write(data)
        deadline = now + WRITE_SECONDS
        until data.empty?
          written = @socket.write_nonblock(data, exception: false)
          next wait_for(written, deadline) if written.is_a?(Symbol)

          data = data.byteslice(written..)
        end
      end

      private

      def start_driver
        driver = WebSocket::Driver.client(self, max_length: MAX_MESSAGE_BYTES)
        @headers.each { |name, value| driver.set_header(name, value) }
        driver.on(:message) { |event| yield event.data.to_s }
        driver.on(:close) { @closed = true }
        # A handshake that was refused, or a service that broke the protocol. The
        # driver's close follows either way.
        driver.on(:error) { @refused = driver.status unless driver.status.to_i == 101 }
        driver.start
        driver
      end

      def exchange(driver)
        ready, = IO.select([@wake_reader, @socket], nil, nil, TICK_SECONDS)
        drain_wake if ready&.include?(@wake_reader)
        receive(driver)
        check_open
        send_waiting(driver) if driver.state == :open
        yield nil unless @stopping
      end

      # Reads until nothing is left: a TLS socket can hold bytes that no select sees.
      def receive(driver)
        loop do
          chunk = @socket.read_nonblock(READ_BYTES, exception: false)
          return if chunk.is_a?(Symbol)

          @closed = true if chunk.nil?
          return if chunk.nil?

          driver.parse(chunk)
          return if @closed
        end
      end

      def check_open
        raise Refused.new(http_status: @refused) if @refused
        raise Dropped, 'the service closed the connection' if @closed && !@stopping
      end

      def send_waiting(driver)
        driver.text(@outbox.pop(true)) until @outbox.empty?
      end

      # A goodbye the service may hear; nobody waits for its answer.
      def leave(driver)
        return unless driver.state == :open

        send_waiting(driver)
        driver.close
      end

      # --- the socket ---------------------------------------------------------

      def open_socket
        uri = URI.parse(url)
        tcp = Socket.tcp(uri.host, uri.port, connect_timeout: CONNECT_SECONDS, resolv_timeout: CONNECT_SECONDS)
        tcp.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
        @socket = uri.scheme == 'wss' ? secure(tcp, uri.host) : tcp
      rescue SystemCallError, IOError, SocketError, OpenSSL::SSL::SSLError => e
        tcp&.close
        raise Unreachable, "the service cannot be reached (#{e.class})"
      end

      def secure(tcp, host)
        context = OpenSSL::SSL::SSLContext.new
        context.set_params(verify_mode: OpenSSL::SSL::VERIFY_PEER, verify_hostname: true)
        socket = OpenSSL::SSL::SSLSocket.new(tcp, context)
        socket.hostname = host
        socket.sync_close = true
        deadline = now + CONNECT_SECONDS
        loop do
          answer = socket.connect_nonblock(exception: false)
          return socket unless answer.is_a?(Symbol)

          wait_for(answer, deadline, tcp)
        end
      end

      def wait_for(direction, deadline, socket = @socket)
        left = deadline - now
        ready = left.positive? && if direction == :wait_readable
                                    IO.select([socket], nil, nil, left)
                                  else
                                    IO.select(nil, [socket], nil, left)
                                  end
        raise IO::TimeoutError, 'the service did not answer in time' unless ready
      end

      def close_everything
        [@socket, @wake_reader, @wake_writer].each { |io| io&.close }
      rescue SystemCallError, IOError, OpenSSL::SSL::SSLError
        nil
      end

      # --- waking the thread ----------------------------------------------------

      # One byte is enough, and a full pipe has enough; a closed one needs none.
      def wake
        @wake_writer.write_nonblock('.', exception: false)
      rescue IOError, Errno::EPIPE
        nil
      end

      def drain_wake
        @wake_reader.read_nonblock(READ_BYTES, exception: false)
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
