# Compares user-entered "real" month-start balances (ReconciliationCheckpoint)
# against the account's calculated balances, one row per month boundary, to
# localize the month where transactions went missing.
#
# Convention: the "real" balance at day 1 of a month is compared against the
# CLOSE OF THE PREVIOUS DAY (the balance you "wake up" with on the 1st), i.e.
# Balance#end_balance of the last day of the previous month, carried forward
# from the most recent balance on-or-before that day.
class Account::ReconciliationReport
  TOLERANCE = 0.01.to_d

  Row = Struct.new(:date, :real, :calculated, :delta, :delta_change, :status, keyword_init: true) do
    def ok?       = status == :ok
    def drift?    = status == :drift
    def no_data?  = status == :no_data

    # True on the month where NEW drift appears (vs. carried-over drift from a
    # prior month). This is where the user should go dig for missing transactions.
    def drift_origin?
      drift? && delta_change.present? && delta_change.abs > TOLERANCE
    end
  end

  attr_reader :account, :as_of, :currency

  def initialize(account, as_of: Date.current)
    @account = account
    @as_of = as_of.to_date
    @currency = account.currency
  end

  def rows
    @rows ||= build_rows
  end

  def drift?
    rows.any?(&:drift?)
  end

  private
    def build_rows
      last_delta = nil

      months.map do |month|
        real = checkpoints_by_date[month]&.balance
        calc = calculated_at(month)
        delta = real && calc ? real - calc : nil

        status =
          if real.nil? || calc.nil?
            :no_data
          elsif delta.abs <= TOLERANCE
            :ok
          else
            :drift
          end

        delta_change = delta && last_delta ? delta - last_delta : nil
        last_delta = delta unless delta.nil?

        Row.new(
          date: month,
          real: real,
          calculated: calc,
          delta: delta,
          delta_change: delta_change,
          status: status
        )
      end
    end

    def months
      start_month = first_activity_date.beginning_of_month
      end_month = as_of.beginning_of_month
      return [] if start_month > end_month

      result = []
      current = start_month
      while current <= end_month
        result << current
        current = current.next_month
      end
      result
    end

    def first_activity_date
      @first_activity_date ||= [
        account.entries.minimum(:date),
        account.balances.minimum(:date)
      ].compact.min || as_of
    end

    def checkpoints_by_date
      @checkpoints_by_date ||= account.reconciliation_checkpoints.index_by(&:date)
    end

    # Balance at the close of the day before `month`, carrying forward the most
    # recent balance on-or-before that day.
    def calculated_at(month)
      close_date = month.prev_day
      sorted_balances.reverse_each.find { |b| b.date <= close_date }&.end_balance
    end

    def sorted_balances
      @sorted_balances ||= account.balances.where(currency: currency).order(:date).to_a
    end
end
