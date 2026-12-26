# frozen_string_literal: true

module Lograge
  module Formatters
    class Logfmt
      ESCAPES = { '\\' => '\\\\', '"' => '\\"', "\n" => '\\n', "\r" => '\\r' }.freeze

      def call(data)
        fields_to_display(data)
          .map { |key| format(key, data[key]) }
          .join(' ')
      end

      private

      def fields_to_display(data)
        data.keys
      end

      def format(key, value)
        "#{key}=#{parse_value(value)}"
      end

      def parse_value(value)
        return '' if value.nil?
        return value.to_s if [true, false].include?(value) || value.is_a?(Integer)
        return Kernel.format('%.2f', value) if value.is_a? Float

        quote(value.to_s)
      end

      def quote(string)
        return string unless string.empty? || string.match?(/[ =\\"\n\r]/)

        "\"#{string.gsub(/[\\"\n\r]/, ESCAPES)}\""
      end
    end
  end
end
