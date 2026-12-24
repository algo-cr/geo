require "./errors"
require "./geometry"

module Geo
  # OGC Well-Known Binary (WKB) and PostGIS Extended Well-Known Binary (EWKB)
  # encoder and decoder supporting NDR (little-endian) and XDR (big-endian),
  # SRID tags (`0x2000_0000`), ISO/EWKB Z/M/ZM inputs (projected to 2D XY on
  # decode), all 7 OGC Simple Feature geometry types, and `EMPTY` geometries.
  #
  # ```
  # pt = Geo::Point.new(-74.006, 40.7128, srid: 4326)
  #
  # # Standard OGC WKB (little-endian NDR)
  # wkb = Geo::WKB.encode(pt)
  # Geo::WKB.decode(wkb) # => Geo::Point(-74.006, 40.7128)
  #
  # # PostGIS EWKB preserving SRID (big-endian XDR)
  # ewkb = Geo::WKB.encode(pt, ewkb: true, little_endian: false)
  # decoded = Geo::WKB.decode(ewkb)
  # decoded.srid # => 4326
  # ```
  module WKB
    # Big-endian (XDR) WKB byte-order marker (`0_u8`).
    BYTE_ORDER_XDR = 0_u8

    # Little-endian (NDR) WKB byte-order marker (`1_u8`).
    BYTE_ORDER_NDR = 1_u8

    # OGC WKB geometry type code for `Geo::Point`.
    TYPE_POINT = 1_u32

    # OGC WKB geometry type code for `Geo::LineString`.
    TYPE_LINESTRING = 2_u32

    # OGC WKB geometry type code for `Geo::Polygon`.
    TYPE_POLYGON = 3_u32

    # OGC WKB geometry type code for `Geo::MultiPoint`.
    TYPE_MULTIPOINT = 4_u32

    # OGC WKB geometry type code for `Geo::MultiLineString`.
    TYPE_MULTILINESTRING = 5_u32

    # OGC WKB geometry type code for `Geo::MultiPolygon`.
    TYPE_MULTIPOLYGON = 6_u32

    # OGC WKB geometry type code for `Geo::GeometryCollection`.
    TYPE_GEOMETRYCOLLECTION = 7_u32

    # PostGIS EWKB type-word flag indicating a 4-byte SRID follows the type code.
    EWKB_SRID_FLAG = 0x2000_0000_u32

    # PostGIS EWKB type-word flag indicating Z coordinates are present.
    EWKB_Z_FLAG = 0x8000_0000_u32

    # PostGIS EWKB type-word flag indicating M (measure) coordinates are present.
    EWKB_M_FLAG = 0x4000_0000_u32

    # Bitmask extracting the base WKB geometry type (including ISO 1000/2000/3000 Z/M/ZM offsets).
    TYPE_MASK = 0x0000_FFFF_u32

    # Maximum permitted nesting depth when decoding collection geometries (`64`).
    MAX_NESTING_DEPTH = 64

    # Encodes `geom` into WKB or PostGIS EWKB bytes.
    #
    # When `ewkb` is `true` and `geom.srid != 0`, sets `EWKB_SRID_FLAG` and writes
    # the 4-byte SRID in the header. Set `little_endian` to `true` for NDR (default)
    # or `false` for XDR (big-endian). Polygon rings are automatically closed if the
    # first and last vertices differ, and empty points are encoded as `(NaN, NaN)`.
    #
    # Raises `Geo::WKBError` if `geom` is an unsupported `Geometry` subclass.
    def self.encode(geom : Geometry, ewkb : Bool = false, little_endian : Bool = true) : Bytes
      include_srid = ewkb && geom.srid != 0
      total = encoded_size(geom, include_srid)
      buf = Bytes.new(total)
      ptr = buf.to_unsafe
      if little_endian
        write_geometry_le(ptr, 0, geom, include_srid)
      else
        write_geometry_be(ptr, 0, geom, include_srid)
      end
      buf
    end

    # Decodes an OGC WKB or PostGIS EWKB binary payload into a `Geo::Geometry`.
    #
    # Supports both NDR (little-endian) and XDR (big-endian) byte orders, EWKB
    # SRID headers (propagated to child geometries), and ISO (`1000`/`2000`/`3000`)
    # or EWKB (`EWKB_Z_FLAG`/`EWKB_M_FLAG`) 3D/4D coordinates projected to 2D XY.
    #
    # Raises `Geo::WKBError` if `bytes` is truncated, has an invalid byte order or
    # type code, declares an element count exceeding remaining bytes, contains
    # invalid ring/line vertex counts, has mismatched multi-geometry member types,
    # or exceeds `MAX_NESTING_DEPTH`.
    def self.decode(bytes : Bytes) : Geometry
      reader = Reader.new(bytes)
      reader.read_geometry(inherited_srid: 0, depth: 0)
    end

    @[AlwaysInline]
    private def self.ring_encoded_size(ring : Array(Point)) : Int32
      n = ring.size
      if n == 0
        4
      else
        first = ring.to_unsafe[0]
        last = ring.to_unsafe[n - 1]
        count = (first.x != last.x || first.y != last.y || first.empty? != last.empty?) ? (n + 1) : n
        4 + count * 16
      end
    end

    private def self.encoded_size(geom : Geometry, include_srid : Bool) : Int32
      hdr = include_srid ? 9 : 5
      case geom
      when Point
        hdr + 16
      when LineString
        hdr + 4 + geom.points.size * 16
      when Polygon
        if geom.empty?
          hdr + 4
        else
          sz = hdr + 4 + ring_encoded_size(geom.exterior)
          if hs = geom.holes_storage
            i = 0
            hn = hs.size
            hptr = hs.to_unsafe
            while i < hn
              sz += ring_encoded_size(hptr[i])
              i += 1
            end
          end
          sz
        end
      when MultiPoint
        hdr + 4 + geom.points.size * 21
      when MultiLineString
        sz = hdr + 4
        geom.lines.each { |l| sz += encoded_size(l, false) }
        sz
      when MultiPolygon
        sz = hdr + 4
        geom.polygons.each { |p| sz += encoded_size(p, false) }
        sz
      when GeometryCollection
        sz = hdr + 4
        geom.geometries.each { |g| sz += encoded_size(g, false) }
        sz
      else
        raise WKBError.new("Unsupported geometry type for WKB: #{geom.class}")
      end
    end

    @[AlwaysInline]
    private def self.put_u32_le(ptr : Pointer(UInt8), pos : Int32, v : UInt32) : Int32
      {% if flag?(:big_endian) %}
        sv = Intrinsics.bswap32(v)
        Intrinsics.memcpy(ptr + pos, pointerof(sv).as(Pointer(UInt8)), 4_u64, false)
      {% else %}
        Intrinsics.memcpy(ptr + pos, pointerof(v).as(Pointer(UInt8)), 4_u64, false)
      {% end %}
      pos + 4
    end

    @[AlwaysInline]
    private def self.put_f64_le(ptr : Pointer(UInt8), pos : Int32, v : Float64) : Int32
      {% if flag?(:big_endian) %}
        sv = Intrinsics.bswap64(v.unsafe_as(UInt64))
        Intrinsics.memcpy(ptr + pos, pointerof(sv).as(Pointer(UInt8)), 8_u64, false)
      {% else %}
        Intrinsics.memcpy(ptr + pos, pointerof(v).as(Pointer(UInt8)), 8_u64, false)
      {% end %}
      pos + 8
    end

    @[AlwaysInline]
    private def self.put_u32_be(ptr : Pointer(UInt8), pos : Int32, v : UInt32) : Int32
      {% if flag?(:big_endian) %}
        Intrinsics.memcpy(ptr + pos, pointerof(v).as(Pointer(UInt8)), 4_u64, false)
      {% else %}
        sv = Intrinsics.bswap32(v)
        Intrinsics.memcpy(ptr + pos, pointerof(sv).as(Pointer(UInt8)), 4_u64, false)
      {% end %}
      pos + 4
    end

    @[AlwaysInline]
    private def self.put_f64_be(ptr : Pointer(UInt8), pos : Int32, v : Float64) : Int32
      {% if flag?(:big_endian) %}
        Intrinsics.memcpy(ptr + pos, pointerof(v).as(Pointer(UInt8)), 8_u64, false)
      {% else %}
        sv = Intrinsics.bswap64(v.unsafe_as(UInt64))
        Intrinsics.memcpy(ptr + pos, pointerof(sv).as(Pointer(UInt8)), 8_u64, false)
      {% end %}
      pos + 8
    end

    private def self.write_ring_le(ptr : Pointer(UInt8), pos : Int32, ring : Array(Point)) : Int32
      n = ring.size
      if n == 0
        return put_u32_le(ptr, pos, 0_u32)
      end
      rptr = ring.to_unsafe
      first = rptr[0]
      last = rptr[n - 1]
      needs_close = first.x != last.x || first.y != last.y || first.empty? != last.empty?
      count = needs_close ? n + 1 : n
      pos = put_u32_le(ptr, pos, count.to_u32)
      i = 0
      while i < n
        pt = rptr[i]
        pos = put_f64_le(ptr, pos, pt.x)
        pos = put_f64_le(ptr, pos, pt.y)
        i += 1
      end
      if needs_close
        pos = put_f64_le(ptr, pos, first.x)
        pos = put_f64_le(ptr, pos, first.y)
      end
      pos
    end

    private def self.write_ring_be(ptr : Pointer(UInt8), pos : Int32, ring : Array(Point)) : Int32
      n = ring.size
      if n == 0
        return put_u32_be(ptr, pos, 0_u32)
      end
      rptr = ring.to_unsafe
      first = rptr[0]
      last = rptr[n - 1]
      needs_close = first.x != last.x || first.y != last.y || first.empty? != last.empty?
      count = needs_close ? n + 1 : n
      pos = put_u32_be(ptr, pos, count.to_u32)
      i = 0
      while i < n
        pt = rptr[i]
        pos = put_f64_be(ptr, pos, pt.x)
        pos = put_f64_be(ptr, pos, pt.y)
        i += 1
      end
      if needs_close
        pos = put_f64_be(ptr, pos, first.x)
        pos = put_f64_be(ptr, pos, first.y)
      end
      pos
    end

    private def self.write_geometry_le(ptr : Pointer(UInt8), pos : Int32, geom : Geometry, include_srid : Bool) : Int32
      ptr[pos] = BYTE_ORDER_NDR
      pos += 1
      case geom
      when Point
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_POINT | EWKB_SRID_FLAG) : TYPE_POINT)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        if geom.empty?
          pos = put_f64_le(ptr, pos, Float64::NAN)
          pos = put_f64_le(ptr, pos, Float64::NAN)
        else
          pos = put_f64_le(ptr, pos, geom.x)
          pos = put_f64_le(ptr, pos, geom.y)
        end
      when LineString
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_LINESTRING | EWKB_SRID_FLAG) : TYPE_LINESTRING)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        pts = geom.points
        n = pts.size
        pos = put_u32_le(ptr, pos, n.to_u32)
        pptr = pts.to_unsafe
        i = 0
        while i < n
          pt = pptr[i]
          pos = put_f64_le(ptr, pos, pt.x)
          pos = put_f64_le(ptr, pos, pt.y)
          i += 1
        end
      when Polygon
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_POLYGON | EWKB_SRID_FLAG) : TYPE_POLYGON)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        if geom.empty?
          pos = put_u32_le(ptr, pos, 0_u32)
        else
          hs = geom.holes_storage
          hn = hs ? hs.size : 0
          pos = put_u32_le(ptr, pos, (1 + hn).to_u32)
          pos = write_ring_le(ptr, pos, geom.exterior)
          if hs && hn > 0
            hptr = hs.to_unsafe
            i = 0
            while i < hn
              pos = write_ring_le(ptr, pos, hptr[i])
              i += 1
            end
          end
        end
      when MultiPoint
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_MULTIPOINT | EWKB_SRID_FLAG) : TYPE_MULTIPOINT)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        pts = geom.points
        n = pts.size
        pos = put_u32_le(ptr, pos, n.to_u32)
        pptr = pts.to_unsafe
        i = 0
        while i < n
          pt = pptr[i]
          ptr[pos] = BYTE_ORDER_NDR
          pos += 1
          pos = put_u32_le(ptr, pos, TYPE_POINT)
          if pt.empty?
            pos = put_f64_le(ptr, pos, Float64::NAN)
            pos = put_f64_le(ptr, pos, Float64::NAN)
          else
            pos = put_f64_le(ptr, pos, pt.x)
            pos = put_f64_le(ptr, pos, pt.y)
          end
          i += 1
        end
      when MultiLineString
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_MULTILINESTRING | EWKB_SRID_FLAG) : TYPE_MULTILINESTRING)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        lines = geom.lines
        pos = put_u32_le(ptr, pos, lines.size.to_u32)
        lines.each { |l| pos = write_geometry_le(ptr, pos, l, false) }
      when MultiPolygon
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_MULTIPOLYGON | EWKB_SRID_FLAG) : TYPE_MULTIPOLYGON)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        polys = geom.polygons
        pos = put_u32_le(ptr, pos, polys.size.to_u32)
        polys.each { |p| pos = write_geometry_le(ptr, pos, p, false) }
      when GeometryCollection
        pos = put_u32_le(ptr, pos, include_srid ? (TYPE_GEOMETRYCOLLECTION | EWKB_SRID_FLAG) : TYPE_GEOMETRYCOLLECTION)
        pos = put_u32_le(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        geoms = geom.geometries
        pos = put_u32_le(ptr, pos, geoms.size.to_u32)
        geoms.each { |g| pos = write_geometry_le(ptr, pos, g, false) }
      else
        raise WKBError.new("Unsupported geometry type for WKB: #{geom.class}")
      end
      pos
    end

    private def self.write_geometry_be(ptr : Pointer(UInt8), pos : Int32, geom : Geometry, include_srid : Bool) : Int32
      ptr[pos] = BYTE_ORDER_XDR
      pos += 1
      case geom
      when Point
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_POINT | EWKB_SRID_FLAG) : TYPE_POINT)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        if geom.empty?
          pos = put_f64_be(ptr, pos, Float64::NAN)
          pos = put_f64_be(ptr, pos, Float64::NAN)
        else
          pos = put_f64_be(ptr, pos, geom.x)
          pos = put_f64_be(ptr, pos, geom.y)
        end
      when LineString
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_LINESTRING | EWKB_SRID_FLAG) : TYPE_LINESTRING)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        pts = geom.points
        pos = put_u32_be(ptr, pos, pts.size.to_u32)
        pts.each do |pt|
          pos = put_f64_be(ptr, pos, pt.x)
          pos = put_f64_be(ptr, pos, pt.y)
        end
      when Polygon
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_POLYGON | EWKB_SRID_FLAG) : TYPE_POLYGON)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        if geom.empty?
          pos = put_u32_be(ptr, pos, 0_u32)
        else
          hs = geom.holes_storage
          hn = hs ? hs.size : 0
          pos = put_u32_be(ptr, pos, (1 + hn).to_u32)
          pos = write_ring_be(ptr, pos, geom.exterior)
          hs.try(&.each { |h| pos = write_ring_be(ptr, pos, h) })
        end
      when MultiPoint
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_MULTIPOINT | EWKB_SRID_FLAG) : TYPE_MULTIPOINT)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        pts = geom.points
        pos = put_u32_be(ptr, pos, pts.size.to_u32)
        pts.each { |pt| pos = write_geometry_be(ptr, pos, pt, false) }
      when MultiLineString
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_MULTILINESTRING | EWKB_SRID_FLAG) : TYPE_MULTILINESTRING)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        lines = geom.lines
        pos = put_u32_be(ptr, pos, lines.size.to_u32)
        lines.each { |l| pos = write_geometry_be(ptr, pos, l, false) }
      when MultiPolygon
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_MULTIPOLYGON | EWKB_SRID_FLAG) : TYPE_MULTIPOLYGON)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        polys = geom.polygons
        pos = put_u32_be(ptr, pos, polys.size.to_u32)
        polys.each { |p| pos = write_geometry_be(ptr, pos, p, false) }
      when GeometryCollection
        pos = put_u32_be(ptr, pos, include_srid ? (TYPE_GEOMETRYCOLLECTION | EWKB_SRID_FLAG) : TYPE_GEOMETRYCOLLECTION)
        pos = put_u32_be(ptr, pos, geom.srid.unsafe_as(UInt32)) if include_srid
        geoms = geom.geometries
        pos = put_u32_be(ptr, pos, geoms.size.to_u32)
        geoms.each { |g| pos = write_geometry_be(ptr, pos, g, false) }
      else
        raise WKBError.new("Unsupported geometry type for WKB: #{geom.class}")
      end
      pos
    end

    private struct Reader
      @ptr : Pointer(UInt8)
      @pos : Int32
      @len : Int32

      def initialize(bytes : Bytes)
        @ptr = bytes.to_unsafe
        @pos = 0
        @len = bytes.size
      end

      def read_geometry(inherited_srid : Int32, depth : Int32) : Geometry
        if depth > MAX_NESTING_DEPTH
          raise WKBError.new("WKB nesting depth exceeds maximum (#{MAX_NESTING_DEPTH})")
        end

        ensure_bytes(5)
        bo = @ptr[@pos]
        @pos += 1
        le = case bo
             when BYTE_ORDER_NDR then true
             when BYTE_ORDER_XDR then false
             else
               raise WKBError.new("Invalid WKB byte order: #{bo}")
             end

        raw_type = read_u32_unchecked(le)
        has_srid = (raw_type & EWKB_SRID_FLAG) != 0_u32
        has_z = (raw_type & EWKB_Z_FLAG) != 0_u32
        has_m = (raw_type & EWKB_M_FLAG) != 0_u32

        base_type = raw_type & TYPE_MASK
        # Support ISO WKB Z/M/ZM offsets (1000/2000/3000)
        if base_type >= 1000_u32
          if base_type >= 3000_u32 && base_type < 4000_u32
            has_z = true
            has_m = true
            base_type -= 3000_u32
          elsif base_type >= 2000_u32 && base_type < 3000_u32
            has_m = true
            base_type -= 2000_u32
          elsif base_type < 2000_u32
            has_z = true
            base_type -= 1000_u32
          end
        end

        srid = inherited_srid
        if has_srid
          ensure_bytes(4)
          srid = read_u32_unchecked(le).unsafe_as(Int32)
        end

        coord_stride = 2 + (has_z ? 1 : 0) + (has_m ? 1 : 0)
        coord_bytes = coord_stride * 8

        case base_type
        when TYPE_POINT
          ensure_bytes(coord_bytes)
          read_point_unchecked(le, coord_stride, srid)
        when TYPE_LINESTRING
          count = read_count(le, min_elem_bytes: coord_bytes)
          if count == 0
            LineString.empty(srid: srid)
          elsif count == 1
            raise WKBError.new("WKB LineString cannot have 1 point")
          else
            pts, bb = read_points_with_bbox(count, le, coord_stride)
            LineString.new_with_bbox(pts, bb, srid: srid)
          end
        when TYPE_POLYGON
          num_rings = read_count(le, min_elem_bytes: 4)
          if num_rings == 0
            Polygon.empty(srid: srid)
          else
            ext_count = read_count(le, min_elem_bytes: coord_bytes)
            if ext_count == 0
              raise WKBError.new("Empty WKB Polygon cannot have holes") if num_rings > 1
              Polygon.empty(srid: srid)
            else
              if ext_count < 3
                raise WKBError.new("WKB Polygon exterior ring requires at least 3 points, got #{ext_count}")
              end
              exterior, ext_bb = read_points_with_bbox(ext_count, le, coord_stride)
              if num_rings == 1
                Polygon.new_with_bbox(exterior, nil, ext_bb, srid: srid)
              else
                holes = Array(Array(Point)).new(num_rings - 1)
                ri = 1
                while ri < num_rings
                  hcount = read_count(le, min_elem_bytes: coord_bytes)
                  if hcount < 3
                    raise WKBError.new("WKB Polygon hole ring requires at least 3 points, got #{hcount}")
                  end
                  holes << read_points_unchecked(hcount, le, coord_stride)
                  ri += 1
                end
                Polygon.new_with_bbox(exterior, holes, ext_bb, srid: srid)
              end
            end
          end
        when TYPE_MULTIPOINT
          count = read_count(le, min_elem_bytes: 5)
          if count == 0
            MultiPoint.empty(srid: srid)
          else
            # Fast path when all sub-points are standard 2D LE WKB points (21 bytes each)
            if le && @pos + count * 21 <= @len && all_simple_le_points?(@ptr + @pos, count)
              p = @ptr + @pos
              @pos += count * 21
              min_x = Float64::INFINITY
              max_x = -Float64::INFINITY
              min_y = Float64::INFINITY
              max_y = -Float64::INFINITY
              any_valid = false
              pts = Array(Point).build(count) do |buf|
                i = 0
                while i < count
                  x = load_f64_le(p + 5)
                  y = load_f64_le(p + 13)
                  p += 21
                  if x.nan? && y.nan?
                    buf[i] = Point.empty(srid: srid)
                  else
                    unless x.nan? || y.nan?
                      min_x = x if x < min_x
                      max_x = x if x > max_x
                      min_y = y if y < min_y
                      max_y = y if y > max_y
                      any_valid = true
                    end
                    buf[i] = Point.new(x, y, srid: srid)
                  end
                  i += 1
                end
                count
              end
              bb = any_valid ? BBox.new(min_x, min_y, max_x, max_y) : BBox.empty
              MultiPoint.new_with_bbox(pts, bb, srid: srid)
            else
              pts = Array(Point).new(count) do
                sub = read_geometry(inherited_srid: srid, depth: depth + 1)
                raise WKBError.new("MultiPoint member must be Point, got #{sub.class}") unless sub.is_a?(Point)
                sub
              end
              MultiPoint.new(pts, srid: srid)
            end
          end
        when TYPE_MULTILINESTRING
          count = read_count(le, min_elem_bytes: 5)
          lines = Array(LineString).new(count) do
            sub = read_geometry(inherited_srid: srid, depth: depth + 1)
            raise WKBError.new("MultiLineString member must be LineString, got #{sub.class}") unless sub.is_a?(LineString)
            sub
          end
          MultiLineString.new(lines, srid: srid)
        when TYPE_MULTIPOLYGON
          count = read_count(le, min_elem_bytes: 5)
          polys = Array(Polygon).new(count) do
            sub = read_geometry(inherited_srid: srid, depth: depth + 1)
            raise WKBError.new("MultiPolygon member must be Polygon, got #{sub.class}") unless sub.is_a?(Polygon)
            sub
          end
          MultiPolygon.new(polys, srid: srid)
        when TYPE_GEOMETRYCOLLECTION
          count = read_count(le, min_elem_bytes: 5)
          geoms = Array(Geometry).new(count) { read_geometry(inherited_srid: srid, depth: depth + 1) }
          GeometryCollection.new(geoms, srid: srid)
        else
          raise WKBError.new("Unsupported WKB geometry type: #{base_type}")
        end
      end

      @[AlwaysInline]
      private def all_simple_le_points?(p : Pointer(UInt8), count : Int32) : Bool
        i = 0
        while i < count
          return false unless p[0] == BYTE_ORDER_NDR && load_u32_le(p + 1) == TYPE_POINT
          p += 21
          i += 1
        end
        true
      end

      @[AlwaysInline]
      private def ensure_bytes(n : Int32) : Nil
        if n < 0 || @pos + n > @len
          raise WKBError.new("Truncated WKB payload at byte #{@pos} (need #{n}, remaining #{@len - @pos})")
        end
      end

      @[AlwaysInline]
      private def load_u32_le(p : Pointer(UInt8)) : UInt32
        v = 0_u32
        Intrinsics.memcpy(pointerof(v).as(Pointer(UInt8)), p, 4_u64, false)
        {% if flag?(:big_endian) %}
          Intrinsics.bswap32(v)
        {% else %}
          v
        {% end %}
      end

      @[AlwaysInline]
      private def load_u32_be(p : Pointer(UInt8)) : UInt32
        v = 0_u32
        Intrinsics.memcpy(pointerof(v).as(Pointer(UInt8)), p, 4_u64, false)
        {% if flag?(:big_endian) %}
          v
        {% else %}
          Intrinsics.bswap32(v)
        {% end %}
      end

      @[AlwaysInline]
      private def load_f64_le(p : Pointer(UInt8)) : Float64
        {% if flag?(:big_endian) %}
          u = 0_u64
          Intrinsics.memcpy(pointerof(u).as(Pointer(UInt8)), p, 8_u64, false)
          Intrinsics.bswap64(u).unsafe_as(Float64)
        {% else %}
          v = 0.0
          Intrinsics.memcpy(pointerof(v).as(Pointer(UInt8)), p, 8_u64, false)
          v
        {% end %}
      end

      @[AlwaysInline]
      private def load_f64_be(p : Pointer(UInt8)) : Float64
        {% if flag?(:big_endian) %}
          v = 0.0
          Intrinsics.memcpy(pointerof(v).as(Pointer(UInt8)), p, 8_u64, false)
          v
        {% else %}
          u = 0_u64
          Intrinsics.memcpy(pointerof(u).as(Pointer(UInt8)), p, 8_u64, false)
          Intrinsics.bswap64(u).unsafe_as(Float64)
        {% end %}
      end

      @[AlwaysInline]
      private def read_u32_unchecked(le : Bool) : UInt32
        p = @ptr + @pos
        @pos += 4
        le ? load_u32_le(p) : load_u32_be(p)
      end

      @[AlwaysInline]
      private def read_count(le : Bool, min_elem_bytes : Int32) : Int32
        ensure_bytes(4)
        raw = read_u32_unchecked(le)
        rem = (@len - @pos).to_u64
        if raw.to_u64 * min_elem_bytes.to_u64 > rem
          raise WKBError.new("WKB element count #{raw} exceeds remaining bytes (#{rem})")
        end
        raw.to_i32
      end

      @[AlwaysInline]
      private def read_point_unchecked(le : Bool, coord_stride : Int32, srid : Int32 = 0) : Point
        p = @ptr + @pos
        @pos += coord_stride * 8
        x = le ? load_f64_le(p) : load_f64_be(p)
        y = le ? load_f64_le(p + 8) : load_f64_be(p + 8)
        if x.nan? && y.nan?
          Point.empty(srid: srid)
        else
          Point.new(x, y, srid: srid)
        end
      end

      private def read_points_with_bbox(count : Int32, le : Bool, coord_stride : Int32) : {Array(Point), BBox}
        stride_bytes = coord_stride * 8
        p = @ptr + @pos
        @pos += count * stride_bytes

        min_x = Float64::INFINITY
        max_x = -Float64::INFINITY
        min_y = Float64::INFINITY
        max_y = -Float64::INFINITY
        has_nan = false

        pts = Array(Point).build(count) do |buf|
          if le
            i = 0
            while i < count
              x = load_f64_le(p)
              y = load_f64_le(p + 8)
              p += stride_bytes
              if x.nan? || y.nan?
                has_nan = true
                buf[i] = (x.nan? && y.nan?) ? Point.empty : Point.new(x, y)
              else
                min_x = x if x < min_x
                max_x = x if x > max_x
                min_y = y if y < min_y
                max_y = y if y > max_y
                buf[i] = Point.new(x, y)
              end
              i += 1
            end
          else
            i = 0
            while i < count
              x = load_f64_be(p)
              y = load_f64_be(p + 8)
              p += stride_bytes
              if x.nan? || y.nan?
                has_nan = true
                buf[i] = (x.nan? && y.nan?) ? Point.empty : Point.new(x, y)
              else
                min_x = x if x < min_x
                max_x = x if x > max_x
                min_y = y if y < min_y
                max_y = y if y > max_y
                buf[i] = Point.new(x, y)
              end
              i += 1
            end
          end
          count
        end

        bb = has_nan ? BBox.empty : BBox.new(min_x, min_y, max_x, max_y)
        {pts, bb}
      end

      private def read_points_unchecked(count : Int32, le : Bool, coord_stride : Int32) : Array(Point)
        stride_bytes = coord_stride * 8
        p = @ptr + @pos
        @pos += count * stride_bytes

        Array(Point).build(count) do |buf|
          if le
            i = 0
            while i < count
              x = load_f64_le(p)
              y = load_f64_le(p + 8)
              p += stride_bytes
              buf[i] = (x.nan? && y.nan?) ? Point.empty : Point.new(x, y)
              i += 1
            end
          else
            i = 0
            while i < count
              x = load_f64_be(p)
              y = load_f64_be(p + 8)
              p += stride_bytes
              buf[i] = (x.nan? && y.nan?) ? Point.empty : Point.new(x, y)
              i += 1
            end
          end
          count
        end
      end
    end
  end

  abstract class Geometry
    # Decodes an OGC WKB or PostGIS EWKB binary payload into a `Geometry`,
    # preserving any embedded SRID. Shorthand for `Geo::WKB.decode`.
    #
    # Raises `Geo::WKBError` if `bytes` is malformed or truncated.
    def self.from_wkb(bytes : Bytes) : Geometry
      WKB.decode(bytes)
    end

    # Encodes this geometry as standard OGC WKB bytes (`little_endian: true` for
    # NDR, `false` for XDR). Shorthand for `Geo::WKB.encode(self, ewkb: false)`.
    def to_wkb(little_endian : Bool = true) : Bytes
      WKB.encode(self, ewkb: false, little_endian: little_endian)
    end

    # Encodes this geometry as PostGIS EWKB bytes, embedding `#srid` when
    # `srid != 0`. Shorthand for `Geo::WKB.encode(self, ewkb: true)`.
    def to_ewkb(little_endian : Bool = true) : Bytes
      WKB.encode(self, ewkb: true, little_endian: little_endian)
    end
  end
end
