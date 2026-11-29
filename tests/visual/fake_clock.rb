# Loaded into every Ruby process of the visual-test Redmine only, through RUBYOPT (see compose.yaml).
# Shifts Ruby's clock so that the process starts at ENV['FAKE_NOW'] and then runs normally.
# Every run therefore shows the same dates and relative times ("3日前"), and screenshots stay comparable.
require 'time'
require 'date'

if ENV['FAKE_NOW'].to_s != ''
  module GreenboardFakeClock
    OFFSET = Time.iso8601(ENV.fetch('FAKE_NOW')) - Time.now

    module TimeNow
      def now(*args, **kwargs)
        super + OFFSET
      end
    end

    module DateToday
      def today(*)
        Time.now.to_date
      end
    end

    module DateTimeNow
      def now(*)
        Time.now.to_datetime
      end
    end
  end

  Time.singleton_class.prepend(GreenboardFakeClock::TimeNow)
  Date.singleton_class.prepend(GreenboardFakeClock::DateToday)
  DateTime.singleton_class.prepend(GreenboardFakeClock::DateTimeNow)
end
