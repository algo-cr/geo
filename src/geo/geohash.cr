require "./errors"
require "./geometry"

module Geo
  # Standard Base32 Geohash encoder and decoder.
  module Geohash
    BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"

    private DECODE_MAP = begin
      table = StaticArray(Int8, 256).new(-1_i8)
      BASE32.each_byte.with_index do |b, idx|
        table[b] = idx.to_i8
        if b >= 'a'.ord.to_u8 && b <= 'z'.ord.to_u8
          table[b - 32_u8] = idx.to_i8
        end
      end
      table
    end

    # Encodes `(lat, lon)` into a Base32 geohash of length `precision` (default `9`).
    def self.encode(lat : Float64, lon : Float64, precision : Int32 = 9) : String
      raise GeohashError.new("Geohash precision must be >= 1, got #{precision}") if precision < 1
      raise GeohashError.new("Latitude #{lat} out of range [-90, 90]") if lat < -90.0 || lat > 90.0 || lat.nan?
      raise GeohashError.new("Longitude #{lon} out of range [-180, 180]") if lon < -180.0 || lon > 180.0 || lon.nan?

      min_lat = -90.0
      max_lat = 90.0
      min_lon = -180.0
      max_lon = 180.0

      is_lon = true
      bit = 0
      ch = 0

      String.build(precision) do |io|
        count = 0
        while count < precision
          if is_lon
            mid = (min_lon + max_lon) * 0.5
            if lon >= mid
              ch = (ch << 1) | 1
              min_lon = mid
            else
              ch <<= 1
              max_lon = mid
            end
          else
            mid = (min_lat + max_lat) * 0.5
            if lat >= mid
              ch = (ch << 1) | 1
              min_lat = mid
            else
              ch <<= 1
              max_lat = mid
            end
          end

          is_lon = !is_lon
          bit += 1
          if bit == 5
            io.write_byte(BASE32.byte_at(ch))
            bit = 0
            ch = 0
            count += 1
          end
        end
      end
    end

    # Decodes a Base32 geohash into its bounding box (`x` = lon, `y` = lat).
    def self.decode_bbox(hash : String) : BBox
      raise GeohashError.new("Geohash cannot be empty") if hash.empty?

      min_lat = -90.0
      max_lat = 90.0
      min_lon = -180.0
      max_lon = 180.0
      is_lon = true

      hash.each_byte do |byte|
        val = DECODE_MAP[byte]
        raise GeohashError.new("Invalid geohash character: #{byte.chr.inspect}") if val < 0

        4.downto(0) do |shift|
          bit_set = ((val >> shift) & 1) == 1
          if is_lon
            mid = (min_lon + max_lon) * 0.5
            if bit_set
              min_lon = mid
            else
              max_lon = mid
            end
          else
            mid = (min_lat + max_lat) * 0.5
            if bit_set
              min_lat = mid
            else
              max_lat = mid
            end
          end
          is_lon = !is_lon
        end
      end

      BBox.new(min_lon, min_lat, max_lon, max_lat)
    end

    # Decodes a Base32 geohash into its center `{lat, lon}` coordinates.
    def self.decode(hash : String) : {Float64, Float64}
      bb = decode_bbox(hash)
      {(bb.min_y + bb.max_y) * 0.5, (bb.min_x + bb.max_x) * 0.5}
    end
  end
end
