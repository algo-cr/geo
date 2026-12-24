module Geo
  # Base error class for all geospatial operations and codecs in `Geo`.
  class Error < Exception
  end

  # Base error class raised when parsing or decoding a geospatial representation fails.
  class ParseError < Error
  end

  # Raised when parsing Well-Known Text (WKT) or PostGIS Extended WKT (EWKT) fails,
  # such as on malformed syntax, invalid SRIDs, unsupported geometry types,
  # insufficient ring/line vertices, or excessive nesting depth.
  class WKTError < ParseError
  end

  # Raised when encoding or decoding Well-Known Binary (WKB) or PostGIS Extended WKB
  # (EWKB) fails, such as on truncated payloads, invalid byte-order markers, unknown
  # geometry type codes, oversized element counts, or excessive nesting depth.
  class WKBError < ParseError
  end

  # Raised when parsing or serializing GeoJSON fails, such as on invalid JSON,
  # missing required fields, unsupported geometry types, or non-finite coordinates.
  class GeoJSONError < ParseError
  end

  # Raised when encoding or decoding a Base32 Geohash fails, such as on
  # out-of-range coordinates, non-positive precision, empty strings, or invalid
  # Base32 characters.
  class GeohashError < Error
  end
end
