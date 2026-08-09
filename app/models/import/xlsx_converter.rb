require "zip"

# Converts an .xlsx spreadsheet (a ZIP of OOXML parts) into a CSV string so the
# existing CSV import pipeline can consume it unchanged. Uses rubyzip + Nokogiri,
# both already in the bundle, so this adds no new dependencies.
#
# Only the first worksheet is read. Shared strings, inline/formula strings,
# booleans and plain numbers are resolved; numeric cells whose style is a date
# format are converted from Excel serial numbers to ISO date strings.
class Import::XlsxConverter
  class InvalidFile < StandardError; end

  # Excel's date epoch. Serial 1 == 1900-01-01; using 1899-12-30 as the base
  # transparently absorbs the historical 1900-leap-year bug for modern dates.
  DATE_EPOCH = Date.new(1899, 12, 30)

  # Built-in numFmt ids that represent dates/times (per ECMA-376).
  BUILTIN_DATE_FORMAT_IDS = ((14..22).to_a + (45..47).to_a).to_set.freeze

  # Upper bound on total decompressed bytes, guarding against zip-bomb uploads.
  MAX_UNCOMPRESSED_SIZE = 50.megabytes

  def self.to_csv(bytes, skip_rows: 0, max_uncompressed: MAX_UNCOMPRESSED_SIZE)
    new(bytes, max_uncompressed: max_uncompressed).to_csv(skip_rows: skip_rows)
  end

  def initialize(bytes, max_uncompressed: MAX_UNCOMPRESSED_SIZE)
    @bytes = bytes
    @max_uncompressed = max_uncompressed
  end

  def to_csv(skip_rows: 0)
    entries = read_zip_entries
    shared = shared_strings(entries)
    date_styles = date_style_indexes(entries)
    rows = worksheet_rows(entries, shared, date_styles)

    rows = rows.drop(skip_rows) if skip_rows.to_i.positive?

    CSV.generate do |csv|
      rows.each { |row| csv << row }
    end
  end

  private

    def read_zip_entries
      entries = {}
      total = 0
      Zip::File.open_buffer(StringIO.new(@bytes)) do |zip|
        zip.each do |entry|
          next unless entry.file?

          total += entry.size
          raise InvalidFile, "Decompressed contents exceed #{@max_uncompressed} bytes" if total > @max_uncompressed

          entries[entry.name] = entry.get_input_stream.read
        end
      end
      entries
    rescue InvalidFile
      raise
    rescue Zip::Error, IOError, StandardError => e
      raise InvalidFile, "Not a readable .xlsx file: #{e.message}"
    end

    def parse(xml)
      doc = Nokogiri::XML(xml)
      doc.remove_namespaces!
      doc
    end

    def shared_strings(entries)
      xml = entries["xl/sharedStrings.xml"]
      return [] if xml.nil?

      parse(xml).xpath("//si").map do |si|
        si.xpath(".//t").map(&:text).join
      end
    end

    # Returns the set of cellXfs indexes whose number format renders a date.
    def date_style_indexes(entries)
      xml = entries["xl/styles.xml"]
      return Set.new if xml.nil?

      doc = parse(xml)

      custom_date_ids = doc.xpath("//numFmts/numFmt").filter_map do |fmt|
        code = fmt["formatCode"].to_s
        fmt["numFmtId"].to_i if date_format_code?(code)
      end.to_set

      doc.xpath("//cellXfs/xf").each_with_index.filter_map do |xf, index|
        num_fmt_id = xf["numFmtId"].to_i
        index if BUILTIN_DATE_FORMAT_IDS.include?(num_fmt_id) || custom_date_ids.include?(num_fmt_id)
      end.to_set
    end

    def date_format_code?(code)
      stripped = code.gsub(/\[[^\]]*\]/, "").gsub(/"[^"]*"/, "")
      stripped.match?(/[dmyhs]/i)
    end

    def worksheet_rows(entries, shared, date_styles)
      xml = entries[first_worksheet_path(entries)]
      raise InvalidFile, "No worksheet found" if xml.nil?

      parse(xml).xpath("//sheetData/row").map do |row|
        cells = {}
        max_index = -1

        row.xpath("./c").each do |cell|
          index = column_index(cell["r"])
          cells[index] = cell_value(cell, shared, date_styles)
          max_index = index if index > max_index
        end

        (0..max_index).map { |i| cells[i] }
      end
    end

    def first_worksheet_path(entries)
      workbook = entries["xl/workbook.xml"]
      rels = entries["xl/_rels/workbook.xml.rels"]
      return "xl/worksheets/sheet1.xml" if workbook.nil? || rels.nil?

      first_sheet = parse(workbook).xpath("//sheets/sheet").first
      r_id = first_sheet&.attribute("id")&.value
      return "xl/worksheets/sheet1.xml" if r_id.nil?

      target = parse(rels).xpath("//Relationship").find { |r| r["Id"] == r_id }&.[]("Target")
      return "xl/worksheets/sheet1.xml" if target.nil?

      target = target.sub(%r{\A/}, "")
      target.start_with?("xl/") ? target : "xl/#{target}"
    end

    def cell_value(cell, shared, date_styles)
      type = cell["t"]

      case type
      when "s"
        shared[cell.at_xpath("./v")&.text.to_i]
      when "inlineStr"
        cell.xpath("./is//t").map(&:text).join
      when "str", "b"
        cell.at_xpath("./v")&.text
      else
        numeric_value(cell, date_styles)
      end
    end

    def numeric_value(cell, date_styles)
      raw = cell.at_xpath("./v")&.text
      return nil if raw.nil?

      style_index = cell["s"].to_i
      if date_styles.include?(style_index)
        (DATE_EPOCH + raw.to_f.floor).iso8601
      else
        raw
      end
    end

    # "B5" -> 1, "AA10" -> 26. Nil/blank ref falls back to 0.
    def column_index(ref)
      letters = ref.to_s[/\A[A-Z]+/i].to_s.upcase
      letters.each_char.reduce(0) { |acc, ch| acc * 26 + (ch.ord - "A".ord + 1) } - 1
    end
end
