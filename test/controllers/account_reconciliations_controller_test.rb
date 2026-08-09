require "test_helper"

class AccountReconciliationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:depository) # owned by family_admin
  end

  test "upsert creates a checkpoint" do
    assert_difference -> { @account.reconciliation_checkpoints.count }, 1 do
      patch checkpoint_account_reconciliation_url(@account), params: { date: "2024-02-01", balance: "790.00" }
    end

    cp = @account.reconciliation_checkpoints.find_by(date: Date.new(2024, 2, 1))
    assert_equal 790, cp.balance
    assert_equal "USD", cp.currency
  end

  test "upsert normalizes the date and updates the existing month checkpoint" do
    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 2, 1), balance: 100, currency: "USD")

    assert_no_difference -> { @account.reconciliation_checkpoints.count } do
      patch checkpoint_account_reconciliation_url(@account), params: { date: "2024-02-15", balance: "790.00" }
    end

    assert_equal 790, @account.reconciliation_checkpoints.find_by(date: Date.new(2024, 2, 1)).balance
  end

  test "anchor reconciles at the close of the previous month using the checkpoint balance" do
    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 3, 1), balance: 655, currency: "USD")

    Account::ReconciliationManager.any_instance.expects(:reconcile_balance)
      .with(balance: 655.to_d, date: Date.new(2024, 2, 29), dry_run: false)
      .returns(OpenStruct.new(success?: true))

    post anchor_account_reconciliation_url(@account), params: { date: "2024-03-01" }
  end

  test "reconciliation tab renders the report table" do
    @account.reconciliation_checkpoints.create!(date: Date.new(2024, 2, 1), balance: 100, currency: "USD")

    get account_url(@account, tab: "reconciliation")

    assert_response :success
    assert_select "table"
  end

  test "read-only members cannot write checkpoints" do
    sign_in users(:family_member)
    read_only_account = accounts(:credit_card) # shared read_only with family_member

    assert_no_difference -> { read_only_account.reconciliation_checkpoints.count } do
      patch checkpoint_account_reconciliation_url(read_only_account), params: { date: "2024-02-01", balance: "5" }
    end

    assert_response :redirect
  end
end
