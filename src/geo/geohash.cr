require "geohash"
require "./errors"
require "./geometry"

module Geo
  # Standard Base32 Geohash encoder and decoder, delegating to `algo-cr/geohash`
  # and wrapping errors as `Geo::GeohashError`.
  #
  # ```
  # hash = Geo::Geohash.encode(40.7128, -74.0060, precision: 7) # => "dr5regw"
  # lat, lon = Geo::Geohash.decode(hash)
  # bbox = Geo::Geohash.decode_bbox(hash)
  # bbox.contains?(lon, lat) # => true
  # ```
  module Geohash
    # Canonical 32-character Geohash Base32 alphabet (`"0123456789bcdefghjkmnpqrstuvwxyz"`).
    BASE32 = ::Geohash::BASE32

    # Encodes `(lat, lon)` in decimal degrees into a Base32 geohash string of
    # length `precision` (default `9`).
    #
    # Raises `Geo::GeohashError` if `lat` is outside `[-90.0, 90.0]`, `lon` is
    # outside `[-180.0, 180.0]`, either coordinate is non-finite, or `precision <= 0`.
    def self.encode(lat : Float64, lon : Float64, precision : Int32 = 9) : String
      ::Geohash.encode(lat, lon, precision)
    rescue ex : ::Geohash::Error
      raise GeohashError.new(ex.message)
    end

    # Decodes a Base32 geohash (case-insensitive) into its `Geo::BBox`
    # (`min_x`/`max_x` = longitude bounds, `min_y`/`max_y` = latitude bounds).
    #
    # Raises `Geo::GeohashError` if `hash` is empty or contains invalid Base32 characters.
    def self.decode_bbox(hash : String) : BBox
      min_lon, min_lat, max_lon, max_lat = ::Geohash.decode_bbox(hash)
      BBox.new(min_lon, min_lat, max_lon, max_lat)
    rescue ex : ::Geohash::Error
      raise GeohashError.new(ex.message)
    end

    # Decodes a Base32 geohash (case-insensitive) into its cell center `{lat, lon}`
    # in decimal degrees.
    #
    # Raises `Geo::GeohashError` if `hash` is empty or contains invalid Base32 characters.
    def self.decode(hash : String) : {Float64, Float64}
      ::Geohash.decode(hash)
    rescue ex : ::Geohash::Error
      raise GeohashError.new(ex.message)
    end
  end
end
