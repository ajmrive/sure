require "test_helper"

class Account::ReconciliationReportTest < ActiveSupport::TestCase
  include BalanceTestHelper

  setup do
    @account = accounts(:depository) # USD, owned by family_admin
  end

  test "builds one row per month boundary from first activity to as_of" do
    create_balance(account: @account, date: Date.new(2024, 1, 31), balance: 790)

    rows = @account.reconciliation_report(as_of: Date.new(2024, 3, 15)).rows

    assert_equal [ Date.new(2024, 1, 1), Date.new(2024, 2, 1), Date.new(2024, 3, 1) ],
                 rows.map(&:date)
  end

  test "calculated balance is the close of the previous day" do
    create_balance(account: @account, date: Date.new(2024, 1, 31), balance: 790)
    create_balance(account: @account, date: Date.new(2024, 2, 28), balance: 700)

    rows = @account.reconciliation_report(as_of: Date.new(2024, 3, 15)).rows
    by_date = rows.index_by(&:date)

    # Feb 1 uses the close of Jan 31
    assert_equal 790, by_date[Date.new(2024, 2, 1)].calculated
    # Mar 1 uses the close of Feb 28
    assert_equal 700, by_date[Date.new(2024, 3, 1)].calculated
  end

  test "carries forward the most recent balance when the previous day has none" do
    create_balance(account: @account, date: Date.new(2024, 1, 15), balance: 500)

    rows = @account.reconciliation_report(as_of: Date.new(2024, 3, 15)).rows
    by_date = rows.index_by(&:date)

    # No balance on Jan 31 or Feb 28 -> carry forward Jan 15
    assert_equal 500, by_date[Date.new(2024, 2, 1)].calculated
    assert_equal 500, by_date[Date.new(2024, 3, 1)].calculated
  end

  test "row without a real checkpoint is no_data" do
    create_balance(account: @account, date: Date.new(2024, 1, 31), balance: 790)

    rows = @account.reconciliation_report(as_of: Date.new(2024, 2, 15)).rows
    feb = rows.find { |r| r.date == Date.new(2024, 2, 1) }

    assert_nil feb.real
    assert_equal :no_data, feb.status
    assert_nil feb.delta
  end

  test "delta within tolerance is ok" do
    create_balance(account: @account, date: Date.new(2024, 1, 31), balance: 790)
    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 2, 1), balance: 790.005, currency: "USD")

    rows = @account.reconciliation_report(as_of: Date.new(2024, 2, 15)).rows
    feb = rows.find { |r| r.date == Date.new(2024, 2, 1) }

    assert_equal :ok, feb.status
  end

  test "flags the month where drift originates and marks later months as carry-over" do
    create_balance(account: @account, date: Date.new(2024, 1, 31), balance: 790)
    create_balance(account: @account, date: Date.new(2024, 2, 28), balance: 700)
    create_balance(account: @account, date: Date.new(2024, 3, 31), balance: 655)

    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 2, 1), balance: 790, currency: "USD")
    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 3, 1), balance: 655, currency: "USD")
    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 4, 1), balance: 610, currency: "USD")

    rows = @account.reconciliation_report(as_of: Date.new(2024, 4, 15)).rows
    by_date = rows.index_by(&:date)

    feb = by_date[Date.new(2024, 2, 1)] # real 790 vs calc 790 -> ok
    mar = by_date[Date.new(2024, 3, 1)] # real 655 vs calc 700 -> drift born here
    apr = by_date[Date.new(2024, 4, 1)] # real 610 vs calc 655 -> same -45 drift, carry-over

    assert_equal :ok, feb.status
    assert_equal(-45, mar.delta)
    assert_equal(-45, mar.delta_change) # 0 -> -45 : new drift
    assert mar.drift_origin?

    assert_equal(-45, apr.delta)
    assert_equal 0, apr.delta_change # -45 -> -45 : nothing new this month
    assert_not apr.drift_origin?
  end
end
