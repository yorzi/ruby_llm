# frozen_string_literal: true

module RubyLLM
  class Chat
    # Holds a chat's queued messages in memory. Any thread may queue or
    # withdraw while the conversation loop takes them, and each message is
    # taken or withdrawn once. A message that fails to join, or that a
    # timeout stops, stays queued, with the ones taken after it, and those
    # that joined are already yielded.
    class MessageQueue # :nodoc:
      def initialize(messages = [], &add)
        @add = add
        @messages = messages.to_h { |message| [message.requeue(self), :waiting] }
        @lock = Mutex.new
      end

      def push(content:, attachments:, steer:, sender:)
        queued = QueuedMessage.new(content:, attachments:, steer:, sender:, queue: self)
        @lock.synchronize { @messages[queued] = :waiting }
        queued
      end

      def delete(queued)
        id = queued.respond_to?(:id) ? queued.id : queued
        @lock.synchronize do
          @messages.each do |message, state|
            next if state == :joining || message.id != id

            @messages.delete(message)
            return message
          end
          nil
        end
      end

      def to_a
        @lock.synchronize { @messages.filter_map { |message, state| message unless state == :joining } }
      end

      def steering?
        @lock.synchronize { @messages.any? { |message, state| state != :joining && message.steer? } }
      end

      def none?(steering_only: false)
        @lock.synchronize do
          @messages.none? { |message, state| state == :waiting && (message.steer? || !steering_only) }
        end
      end

      def take(steering_only: false, &)
        Thread.handle_interrupt(Exception => :never) do
          taken = @lock.synchronize do
            @messages.filter_map do |message, state|
              next unless state == :waiting && (message.steer? || !steering_only)

              @messages[message] = :taken
              message
            end
          end
          join_each(taken, &)
        end
      end

      private

      def join_each(taken)
        taken.each do |queued|
          next unless @lock.synchronize { @messages[queued] = :joining if @messages.key?(queued) }

          message = @add.call(queued)
          @lock.synchronize { @messages.delete(queued) }
          Thread.handle_interrupt(Exception => :immediate) { yield message, queued }
        end
      ensure
        @lock.synchronize do
          taken.each { |queued| @messages[queued] = :waiting if @messages.key?(queued) }
        end
      end
    end
  end
end
