# frozen_string_literal: true

# One dictation: somebody speaks in a page, and the words come back while they
# speak. The server stands in between: it takes the audio from the page
# (DictationChannel), passes it to the live speech recognition of the
# organisation, and hands the words back as they arrive.
#
# Entry point: open
module Dictations
  # Nothing is kept. The audio goes through memory to the service and is gone; the
  # words go to the page that spoke them, and to nobody else. No record names a
  # dictation but the usage row (who, how long, which model).
  #
  # ONE thread per dictation holds the connection to the service, from the
  # greeting to the last words. #audio, #finish and #cancel are called from the
  # threads of Action Cable and only hand something over: they ask no database, so
  # speaking holds no connection of the pool.
  #
  # The listener hears, in this order and from that thread:
  #   { event: 'ready', sample_rate: }   speak: the page sends audio from here on
  #   { event: 'text', text: }           the next words, to be appended as they are
  #   { event: 'ended', reason: }        it is over (ENDINGS)
  # After #cancel it hears nothing more.
  #
  # What ends a dictation that nobody ends: its length, a silence, a page that
  # sends nothing any more, a service that does not answer. Each is a limit on what
  # a forgotten microphone costs and on what it overhears.
  class Session
    MAX_SECONDS = 600
    # Without a word: somebody walked away from an open microphone.
    SILENCE_SECONDS = 60
    # Without a piece of audio: the page is gone, or its microphone is.
    STARVED_SECONDS = 15
    # For the connection to the service and its greeting.
    READY_SECONDS = 10
    # For the last words after the end.
    LAST_WORDS_SECONDS = 5
    # How long the end waits for a piece of audio that is still on its way.
    LATE_AUDIO_SECONDS = 1
    # Nobody speaks faster than time passes. The page holds back what was said
    # before the service was ready and sends it at once, hence the head start;
    # beyond it, it is a recording and no dictation.
    HEAD_START_SECONDS = READY_SECONDS + 10

    # done          the person ended it, and the last words are there
    # max_duration, silence, no_audio   a limit above ended it
    # rejected      the service refuses the access (a wrong key, no right to the model)
    # failed        the service does not answer, or broke off
    ENDINGS = %i[done max_duration silence no_audio rejected failed].freeze
    REJECTIONS = [401, 402, 403, 404].freeze

    # A dictation that may begin. It holds its place from here on; #start begins it,
    # once the caller keeps it and can pass audio on.
    # @param recipient [String, nil] the key of the service the page named to the
    #   person (Factory.speech_recipient); another one refuses
    # @return [Session]
    # @raise [Dictations::Refused]
    def self.open(organisation:, user:, recipient:, &listener)
      raise Refused.new(reason: :unavailable) unless organisation.ai_available_for?(:dictation).available?

      route = route_for(organisation)
      raise Refused.new(reason: :recipient_changed) unless route.recipient.key == recipient
      raise Refused.new(reason: :busy) unless Slots.take(user.id)

      begin
        new(organisation: organisation, user: user, route: route, listener: listener)
      rescue StandardError
        Slots.release(user.id)
        raise
      end
    end

    def self.route_for(organisation)
      Lalabase::Llm::Factory.for_feature(:dictation, organisation)
    rescue Lalabase::Llm::QuotaExceededError
      raise Refused.new(reason: :quota_exceeded)
    rescue Lalabase::Llm::AiDisabledError, Lalabase::Llm::Factory::MissingCredentialError
      # The gate in front answers both; this is the moment between the two.
      raise Refused.new(reason: :unavailable)
    end
    private_class_method :route_for

    def initialize(organisation:, user:, route:, listener:)
      @organisation = organisation
      @user = user
      @route = route
      @listener = listener
      @wire, @connection = route.connection
      @incoming = IncomingAudio.new(bytes_per_second: route.protocol.bytes_per_second)
      @lock = Mutex.new
      @started_at = now
    end

    def start
      @thread = Thread.new { run }
      @thread.name = 'dictation'
      @thread.report_on_exception = false
    rescue ThreadError
      # No thread to give the place back (#run does).
      Slots.release(@user.id)
      raise
    end

    # --- from the threads of Action Cable -------------------------------------

    # A piece of audio. Before the service is ready and after the end it is
    # dropped: the page was not asked to send yet, or is about to hear the end.
    def audio(number, encoded)
      @lock.synchronize do
        next if @ready_at.nil? || @ending || @finish_sent

        @incoming.take(number, encoded).each { |piece| @connection.push(@wire.audio(piece)) }
        @heard_at = now
        end_with(:failed) if @incoming.seconds > (now - @ready_at) + HEAD_START_SECONDS
        finish_wire if finish_due?
      end
    rescue IncomingAudio::Invalid => e
      Rails.logger.warn "[Dictation] a piece of audio was not usable (#{e.message})"
      @lock.synchronize { end_with(:failed) }
    end

    # The person stopped speaking.
    # @param count [Integer] how many pieces the page sent
    def finish(count)
      @lock.synchronize do
        next if @finish

        @finish = { count: count.to_i, at: now, reason: :done }
        # Nothing was said yet that the service could write.
        next end_with(:done) unless @ready_at

        finish_wire if finish_due?
      end
    end

    # The page is gone, or threw it away: no last words.
    def cancel
      @lock.synchronize do
        @cancelled = true
        @connection.stop
      end
    end

    # For a caller that has to know it is over (the specs).
    delegate :join, to: :@thread

    private

    def run
      @connection.run { |message| message ? heard(message) : check_the_clock }
      tell_the_end
    rescue Lalabase::Speech::RealtimeConnection::Refused => e
      give_up(REJECTIONS.include?(e.http_status) ? :rejected : :failed, "HTTP #{e.http_status}")
    rescue Lalabase::Speech::RealtimeConnection::Error => e
      give_up(:failed, "#{e.class.name.demodulize}: #{e.message}")
    rescue StandardError => e
      # The class and the place, never the message: it can hold what was said.
      give_up(:failed, "#{e.class} at #{e.backtrace&.first}")
    ensure
      Slots.release(@user.id)
      book
    end

    # A message of the service.
    def heard(message)
      reading = @wire.read(message)
      reading.replies.each { |reply| @connection.push(reply) }
      case reading.kind
      when :ready then ready
      when :text then words(reading.text)
      when :done
        words(reading.text) if reading.text
        @lock.synchronize { end_with(@finish ? @finish[:reason] : :done) }
      when :failed
        Rails.logger.warn "[Dictation] the service reported an error (#{@route.protocol.name.demodulize}, code #{reading.code.inspect})"
        @lock.synchronize { end_with(:failed) }
      end
    end

    def ready
      @lock.synchronize do
        next if @ready_at

        @ready_at = @heard_at = @words_at = now
      end
      tell(event: 'ready', sample_rate: @route.protocol.sample_rate)
    end

    def words(text)
      @words_at = now
      tell(event: 'text', text: text)
    end

    # Every quarter of a second, whether or not anything arrives.
    def check_the_clock
      @lock.synchronize do
        next if @ending
        next (end_with(:failed) if now - @started_at > READY_SECONDS) unless @ready_at
        next finish_by_clock if @finish

        reason = limit_reached
        next unless reason

        @finish = { count: 0, at: now, reason: reason }
        finish_wire
      end
    end

    def limit_reached
      return :max_duration if now - @ready_at > MAX_SECONDS || @incoming.seconds > MAX_SECONDS
      return :no_audio if now - @heard_at > STARVED_SECONDS

      :silence if now - @words_at > SILENCE_SECONDS
    end

    def finish_by_clock
      waited = now - @finish[:at]
      finish_wire if waited > LATE_AUDIO_SECONDS
      end_with(:failed) if waited > LATE_AUDIO_SECONDS + LAST_WORDS_SECONDS
    end

    # Every piece the page sent has come through.
    def finish_due?
      @finish && @incoming.complete_to?(@finish[:count])
    end

    # Asks the service for the last words, once.
    def finish_wire
      return if @finish_sent

      @finish_sent = true
      return end_with(@finish[:reason]) unless @incoming.seconds.positive?

      @wire.finish.each { |message| @connection.push(message) }
    end

    def end_with(reason)
      @ending ||= reason
      @connection.stop
    end

    def give_up(reason, detail)
      # The service hung up after the end was already decided: nothing is lost.
      unless @ending || @cancelled
        Rails.logger.warn "[Dictation] ended without the last words (#{@route.protocol.name.demodulize}, #{detail})"
        @ending = reason
      end
      tell_the_end
    end

    def tell_the_end
      tell(event: 'ended', reason: (@ending || :failed).to_s)
    end

    # A listener that raises ends nothing: the page is gone, the booking is not.
    def tell(**event)
      @listener.call(event) unless @cancelled
    rescue StandardError => e
      Rails.logger.warn "[Dictation] the page could not be told (#{e.class})"
    end

    # What the service was sent is paid for, however it ended. The thread has no
    # request around it: the executor gives the connection back to the pool.
    def book
      seconds = @incoming.seconds
      return unless seconds.positive?

      Rails.application.executor.wrap do
        ActsAsTenant.with_tenant(@organisation) do
          Lalabase::Llm::UsageTracking.record_speech(organisation: @organisation, user: @user, route: @route, seconds: seconds,
                                                     action: Lalabase::Llm::ActionRegistry::DICTATION)
        end
      end
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
