class AccountReconciliationsController < ApplicationController
  before_action :set_account
  before_action :ensure_writable

  # Upsert the user-entered "real" balance for a month boundary.
  def checkpoint
    checkpoint = @account.reconciliation_checkpoints.find_or_initialize_by(
      date: parsed_date.beginning_of_month
    )
    checkpoint.assign_attributes(balance: params[:balance], currency: @account.currency)

    if checkpoint.save
      redirect_to reconciliation_tab_path, notice: t("account_reconciliations.saved")
    else
      redirect_to reconciliation_tab_path, alert: checkpoint.errors.full_messages.to_sentence
    end
  end

  # Anchor the calculated balance to the real balance for a month, creating a
  # Valuation via the existing reconciliation machinery. The anchor lands on the
  # close of the previous day (last day of the previous month), matching the
  # report's comparison convention.
  def anchor
    checkpoint = @account.reconciliation_checkpoints.find_by(date: parsed_date.beginning_of_month)

    if checkpoint.nil?
      redirect_to reconciliation_tab_path, alert: t("account_reconciliations.no_checkpoint")
      return
    end

    result = @account.create_reconciliation(balance: checkpoint.balance, date: checkpoint.date.prev_day)

    if result.success?
      redirect_to reconciliation_tab_path, notice: t("account_reconciliations.anchored")
    else
      redirect_to reconciliation_tab_path, alert: result.error_message
    end
  end

  private
    def set_account
      @account = Current.user.accessible_accounts.find(params[:account_id])
    end

    def ensure_writable
      unless @account.permission_for(Current.user).in?([ :owner, :full_control ])
        redirect_to account_path(@account), alert: t("account_reconciliations.not_authorized")
      end
    end

    def parsed_date
      Date.parse(params[:date].to_s)
    end

    def reconciliation_tab_path
      account_path(@account, tab: "reconciliation")
    end
end
