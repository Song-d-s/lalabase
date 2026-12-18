# frozen_string_literal: true

# How many dictations run at once in this process. Each holds a thread and a
# connection to the service for as long as somebody speaks, and no request limit
# of the application counts what happens on a cable connection.
#
# Entry point: take
module Dictations
  module Slots
    # Two, not one: a person who reloads a page starts again before the server has
    # noticed that the first connection is gone.
    PER_PERSON = 2
    PER_PROCESS = 25

    LOCK = Mutex.new
    HELD = Hash.new(0)
    private_constant :LOCK, :HELD

    module_function

    # @return [Boolean] false when the person or the process has no place left
    def take(user_id)
      LOCK.synchronize do
        next false if HELD[user_id] >= PER_PERSON || HELD.values.sum >= PER_PROCESS

        HELD[user_id] += 1
        true
      end
    end

    def release(user_id)
      LOCK.synchronize do
        HELD[user_id] -= 1
        HELD.delete(user_id) unless HELD[user_id].positive?
      end
    end

    def held(user_id)
      LOCK.synchronize { HELD.fetch(user_id, 0) }
    end
  end
end
