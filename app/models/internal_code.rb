# Internal EAN-13 codes for items the shop makes or packs itself (CATALOGUE-SPEC 3.6).
#
# Shape: 20 + a three-digit store block + a seven-digit counter + the EAN-13 check digit.
# The 20 to 29 prefix is reserved by GS1 for internal use, so a generated code can never
# collide with a real product's barcode. Allocation is deterministic per store, and the
# unique index on barcodes.code stays the final guard.
class InternalCode
  BLOCKS = { "alaila" => "001", "demo" => "002" }.freeze
  FALLBACK_BLOCK = "009"

  # Left-hand odd-parity, left-hand even-parity and right-hand encodings for 0..9.
  L = %w[0001101 0011001 0010011 0111101 0100011 0110001 0101111 0111011 0110111 0001011].freeze
  G = %w[0100111 0110011 0011011 0100001 0011101 0111001 0000101 0010001 0001001 0010111].freeze
  R = %w[1110010 1100110 1101100 1000010 1011100 1001110 1010000 1000100 1001000 1110100].freeze
  PARITY = %w[LLLLLL LLGLGG LLGGLG LLGGGL LGLLGG LGGLLG LGGGLL LGLGLG LGLGGL LGGLGL].freeze

  class << self
    # Next code for this store. A skipped number is fine and is never reused: reusing one
    # would point an old printed label at a different product.
    def next_for(store)
      block = BLOCKS.fetch(store.to_s, FALLBACK_BLOCK)
      digits = format("20%s%07d", block, bump(store))
      digits + check_digit(digits)
    end

    def bump(store, attempt = 0)
      ActiveRecord::Base.transaction do
        row = StoreCounter.lock.find_by(store: store.to_s)
        row ||= StoreCounter.create!(store: store.to_s, internal_code: 0)
        row.update!(internal_code: row.internal_code + 1)
        row.internal_code
      end
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      raise if attempt >= 2
      bump(store, attempt + 1)
    end

    # EAN-13 check digit over the first twelve digits.
    def check_digit(digits)
      sum = digits.to_s.chars.first(12).each_with_index.sum { |c, i| c.to_i * (i.even? ? 1 : 3) }
      ((10 - (sum % 10)) % 10).to_s
    end

    def valid?(code)
      code.to_s.match?(/\A\d{13}\z/) && check_digit(code) == code.to_s[12]
    end

    # Printable label: a normal EAN-13 any scanner reads, quiet zone included.
    def svg(code, module_width: 2, bar_height: 60)
      digits = code.to_s.rjust(13, "0")
      return "" unless digits.match?(/\A\d{13}\z/)
      parity = PARITY[digits[0].to_i]
      bits = +"101"
      digits[1, 6].each_char.with_index { |d, i| bits << (parity[i] == "L" ? L[d.to_i] : G[d.to_i]) }
      bits << "01010"
      digits[7, 6].each_char { |d| bits << R[d.to_i] }
      bits << "101"

      quiet = 10
      width = (bits.length + quiet * 2) * module_width
      bars = +""
      bits.each_char.with_index do |bit, i|
        next unless bit == "1"
        bars << %(<rect x="#{(i + quiet) * module_width}" y="0" width="#{module_width}" height="#{bar_height}" fill="#000"/>)
      end
      <<~SVG
        <svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{bar_height + 18}" viewBox="0 0 #{width} #{bar_height + 18}">
        <rect width="100%" height="100%" fill="#fff"/>
        #{bars}
        <text x="#{width / 2}" y="#{bar_height + 14}" font-family="monospace" font-size="12" text-anchor="middle">#{digits}</text>
        </svg>
      SVG
    end
  end
end
