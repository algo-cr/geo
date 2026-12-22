module Geo
  # Base error class for geospatial operations and codecs.
  class Error < Exception
  end

  # Raised when parsing or decoding a geospatial representation fails.
  class ParseError < Error
  end

  # Raised when parsing Well-Known Text (WKT / EWKT) fails.
  class WKTError < ParseError
  end

  # Raised when encoding or decoding Well-Known Binary (WKB / EWKB) fails.
  class WKBError < ParseError
  end

  # Raised when parsing GeoJSON fails.
  class GeoJSONError < ParseError
  end

  # Raised when encoding or decoding a Geohash fails.
  class GeohashError < Error
  end
end
