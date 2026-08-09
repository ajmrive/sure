require "test_helper"

class Import::XlsxConverterTest < ActiveSupport::TestCase
  setup do
    @bytes = file_fixture("sample_transactions.xlsx").read
  end

  test "converts first worksheet to CSV, skipping preamble rows" do
    csv = Import::XlsxConverter.to_csv(@bytes, skip_rows: 3)
    rows = CSV.parse(csv)

    assert_equal %w[Fecha Concepto Importe Divisa Fecha], rows[0]
    assert_equal 3, rows.length
  end

  test "resolves shared strings and plain numbers" do
    csv = Import::XlsxConverter.to_csv(@bytes, skip_rows: 3)
    rows = CSV.parse(csv)

    assert_equal [ "03/07/2026", "Cafe", "-40.24", "EUR", "2026-07-03" ], rows[1]
  end

  test "converts date-serial cells using their number format" do
    csv = Import::XlsxConverter.to_csv(@bytes, skip_rows: 3)
    rows = CSV.parse(csv)

    # Column E is stored as an Excel date serial (46206/46207), not text
    assert_equal "2026-07-03", rows[1].last
    assert_equal "2026-07-04", rows[2].last
  end

  test "keeps column alignment when a row has gaps" do
    csv = Import::XlsxConverter.to_csv(@bytes, skip_rows: 3)
    rows = CSV.parse(csv)

    # Row 6 omits column B entirely; it must stay blank, not shift left
    assert_equal [ "04/07/2026", nil, "1.22", "EUR", "2026-07-04" ], rows[2]
  end

  test "defaults skip_rows to zero" do
    csv = Import::XlsxConverter.to_csv(@bytes)
    rows = CSV.parse(csv)

    assert_equal "Titulo", rows[0][0]
  end

  test "raises on non-xlsx bytes" do
    assert_raises(Import::XlsxConverter::InvalidFile) do
      Import::XlsxConverter.to_csv("not a zip at all")
    end
  end

  test "raises when decompressed contents exceed the size guard" do
    assert_raises(Import::XlsxConverter::InvalidFile) do
      Import::XlsxConverter.to_csv(@bytes, max_uncompressed: 10)
    end
  end
end
