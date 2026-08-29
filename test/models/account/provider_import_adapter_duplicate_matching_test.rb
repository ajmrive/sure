require "test_helper"

# Duplicate detection for CSV/statement imports that overlap a previous import.
#
# Banks re-render the same movement differently between downloads: the merchant
# name gains or loses a location suffix, and the date flips between transaction
# date and value date. Matching on name + exact date therefore misses real
# duplicates. The raw statement line, which the importer stores in `notes`, is
# stable across downloads and is the reliable key.
class Account::ProviderImportAdapterDuplicateMatchingTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @account = accounts(:depository)
    @adapter = Account::ProviderImportAdapter.new(@account)
  end

  test "matches duplicate by notes when the bank renders the name differently" do
    existing = create_transaction(
      account: @account,
      date: Date.new(2026, 8, 17),
      amount: 29.00,
      currency: "USD",
      name: "Mermelada de tomate      tenerife",
      notes: "5181760027659910 MERMELADA DE TOMATE      TENERIFE       ES"
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 8, 17),
      amount: 29.00,
      currency: "USD",
      name: "Mermelada de tomate",
      notes: "5181760027659910 MERMELADA DE TOMATE      TENERIFE       ES"
    )

    assert_equal existing, duplicate
  end

  test "matches duplicate by notes when the posting date shifts within the window" do
    existing = create_transaction(
      account: @account,
      date: Date.new(2026, 8, 9),
      amount: 14.25,
      currency: "USD",
      name: "Mercadona la estacion    tacoronte",
      notes: "5181760027659910 MERCADONA LA ESTACION    TACORONTE     ES"
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 8, 10),
      amount: 14.25,
      currency: "USD",
      name: "Mercadona la estacion",
      notes: "5181760027659910 MERCADONA LA ESTACION    TACORONTE     ES"
    )

    assert_equal existing, duplicate
  end

  test "does not match by notes outside the date window" do
    create_transaction(
      account: @account,
      date: Date.new(2026, 8, 3),
      amount: 293.94,
      currency: "USD",
      name: "Paypal *barcelogest",
      notes: "5181760027659910 PAYPAL *BARCELOGEST       LONDON       GB"
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 8, 18),
      amount: 293.94,
      currency: "USD",
      name: "Paypal *barcelogest",
      notes: "5181760027659910 PAYPAL *BARCELOGEST       LONDON       GB"
    )

    assert_nil duplicate
  end

  test "does not match a same-day charge whose notes differ" do
    create_transaction(
      account: @account,
      date: Date.new(2026, 8, 17),
      amount: 5.50,
      currency: "USD",
      name: "Varguita cheesecake      san cristobal",
      notes: "5181760027659910 VARGUITA CHEESECAKE      SAN CRISTOBAL ES"
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 8, 17),
      amount: 5.50,
      currency: "USD",
      name: "The cheese cake lab",
      notes: "4940197143112505 THE CHEESE CAKE LAB      SANTA CRUZ DE ES"
    )

    assert_nil duplicate
  end

  test "prefers the entry on the exact date over one inside the window" do
    create_transaction(
      account: @account,
      date: Date.new(2026, 8, 16),
      amount: 12.00,
      currency: "USD",
      name: "Hd tacoronte",
      notes: "4940197143112505 HD TACORONTE             TACORONTE     ES"
    )
    exact = create_transaction(
      account: @account,
      date: Date.new(2026, 8, 17),
      amount: 12.00,
      currency: "USD",
      name: "Hd tacoronte",
      notes: "4940197143112505 HD TACORONTE             TACORONTE     ES"
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 8, 17),
      amount: 12.00,
      currency: "USD",
      name: "Hd tacoronte",
      notes: "4940197143112505 HD TACORONTE             TACORONTE     ES"
    )

    assert_equal exact, duplicate
  end

  # Statements imported before the notes column was mapped have blank notes.
  # Those must keep falling back to the previous name + exact date behaviour.
  test "falls back to name matching when notes are blank" do
    existing = create_transaction(
      account: @account,
      date: Date.new(2026, 2, 2),
      amount: 76.04,
      currency: "USD",
      name: "Cargo por amortizacion de prestamo/credito",
      notes: nil
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 2, 2),
      amount: 76.04,
      currency: "USD",
      name: "Cargo por amortizacion de prestamo/credito",
      notes: nil
    )

    assert_equal existing, duplicate
  end

  test "does not match a blank-notes entry on a shifted date" do
    create_transaction(
      account: @account,
      date: Date.new(2026, 2, 2),
      amount: 76.04,
      currency: "USD",
      name: "Cargo por amortizacion de prestamo/credito",
      notes: nil
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 2, 4),
      amount: 76.04,
      currency: "USD",
      name: "Cargo por amortizacion de prestamo/credito",
      notes: nil
    )

    assert_nil duplicate
  end

  test "skips entries already claimed by the current import" do
    claimed = create_transaction(
      account: @account,
      date: Date.new(2026, 8, 7),
      amount: 1.00,
      currency: "USD",
      name: "Paypal *spalopia sl",
      notes: "5181760027659910 PAYPAL *SPALOPIA SL"
    )

    duplicate = @adapter.find_duplicate_transaction(
      date: Date.new(2026, 8, 7),
      amount: 1.00,
      currency: "USD",
      name: "Paypal *spalopia sl",
      notes: "5181760027659910 PAYPAL *SPALOPIA SL",
      exclude_entry_ids: [ claimed.id ]
    )

    assert_nil duplicate
  end
end
