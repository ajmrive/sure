# A user-entered "real" account balance at a month boundary (day 1 of the
# month). Purely diagnostic: it is NOT an Entry/Valuation and never feeds the
# balance engine, so comparing it against the calculated balance reveals drift
# instead of silently correcting it. See Account::ReconciliationReport.
class ReconciliationCheckpoint < ApplicationRecord
  include Monetizable

  belongs_to :account

  before_validation :normalize_date

  validates :date, :balance, :currency, presence: true
  validates :date, uniqueness: { scope: :account_id }

  monetize :balance

  private
    # Checkpoints are always anchored to the first of the month.
    def normalize_date
      self.date = date.beginning_of_month if date.present?
    end
end
