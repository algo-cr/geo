require "geohash"
require "./errors"
require "./geometry"

module Geo
  # Standard Base32 Geohash encoder and decoder, delegating to `algo-cr/geohash`.
  module Geohash
    BASE32 = ::Geohash::BASE32

    # Encodes `(lat, lon)` into a Base32 geohash of length `precision` (default `9`).
    def self.encode(lat : Float64, lon : Float64, precision : Int32 = 9) : String
      ::Geohash.encode(lat, lon, precision)
    rescue ex : ::Geohash::Error
      raise GeohashError.new(ex.message)
    end

    # Decodes a Base32 geohash into its bounding box (`x` = lon, `y` = lat).
    def self.decode_bbox(hash : String) : BBox
      min_lon, min_lat, max_lon, max_lat = ::Geohash.decode_bbox(hash)
      BBox.new(min_lon, min_lat, max_lon, max_lat)
    rescue ex : ::Geohash::Error
      raise GeohashError.new(ex.message)
    end

    # Decodes a Base32 geohash into its center `{lat, lon}` coordinates.
    def self.decode(hash : String) : {Float64, Float64}
      ::Geohash.decode(hash)
    rescue ex : ::Geohash::Error
      raise GeohashError.new(ex.message)
    end
  end
end
