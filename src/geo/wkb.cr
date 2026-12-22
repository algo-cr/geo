require "./errors"
require "./geometry"

module Geo
  # OGC Well-Known Binary (WKB) and PostGIS Extended Well-Known Binary (EWKB)
  # encoder and decoder supporting NDR (little-endian) and XDR (big-endian),
  # SRID tags (`0x2000_0000`), all 7 OGC Simple Feature types, and `EMPTY`.
  module WKB
    BYTE_ORDER_XDR = 0_u8 # Big-endian
    BYTE_ORDER_NDR = 1_u8 # Little-endian

    TYPE_POINT              = 1_u32
    TYPE_LINESTRING         = 2_u32
    TYPE_POLYGON            = 3_u32
    TYPE_MULTIPOINT         = 4_u32
    TYPE_MULTILINESTRING    = 5_u32
    TYPE_MULTIPOLYGON       = 6_u32
    TYPE_GEOMETRYCOLLECTION = 7_u32

    EWKB_SRID_FLAG = 0x2000_0000_u32
    EWKB_Z_FLAG    = 0x8000_0000_u32
    EWKB_M_FLAG    = 0x4000_0000_u32
    TYPE_MASK      = 0x0000_FFFF_u32

    MAX_NESTING_DEPTH = 64

    def self.encode(geom : Geometry, ewkb : Bool = false, little_endian : Bool = true) : Bytes
      io = IO::Memory.new(64)
      fmt = little_endian ? IO::ByteFormat::LittleEndian : IO::ByteFormat::BigEndian
      bo = little_endian ? BYTE_ORDER_NDR : BYTE_ORDER_XDR
      write_geometry(io, geom, bo, fmt, include_srid: ewkb && geom.srid != 0)
      io.to_slice
    end

    def self.decode(bytes : Bytes) : Geometry
      reader = Reader.new(bytes)
      reader.read_geometry(inherited_srid: 0, depth: 0)
    end

    private def self.write_geometry(
      io : IO::Memory,
      geom : Geometry,
      bo : UInt8,
      fmt : IO::ByteFormat,
      include_srid : Bool,
    ) : Nil
      io.write_byte(bo)
      base_type = case geom
                  when Point              then TYPE_POINT
                  when LineString         then TYPE_LINESTRING
                  when Polygon            then TYPE_POLYGON
                  when MultiPoint         then TYPE_MULTIPOINT
                  when MultiLineString    then TYPE_MULTILINESTRING
                  when MultiPolygon       then TYPE_MULTIPOLYGON
                  when GeometryCollection then TYPE_GEOMETRYCOLLECTION
                  else
                    raise WKBError.new("Unsupported geometry type for WKB: #{geom.class}")
                  end

      type_word = include_srid ? (base_type | EWKB_SRID_FLAG) : base_type
      io.write_bytes(type_word, fmt)
      io.write_bytes(geom.srid, fmt) if include_srid

      case geom
      when Point
        if geom.empty?
          io.write_bytes(Float64::NAN, fmt)
          io.write_bytes(Float64::NAN, fmt)
        else
          io.write_bytes(geom.x, fmt)
          io.write_bytes(geom.y, fmt)
        end
      when LineString
        pts = geom.points
        io.write_bytes(pts.size.to_u32, fmt)
        pts.each do |pt|
          io.write_bytes(pt.x, fmt)
          io.write_bytes(pt.y, fmt)
        end
      when Polygon
        if geom.empty?
          io.write_bytes(0_u32, fmt)
        else
          num_rings = (1 + geom.holes.size).to_u32
          io.write_bytes(num_rings, fmt)
          write_ring(io, geom.exterior, fmt)
          geom.holes.each { |h| write_ring(io, h, fmt) }
        end
      when MultiPoint
        pts = geom.points
        io.write_bytes(pts.size.to_u32, fmt)
        pts.each { |pt| write_geometry(io, pt, bo, fmt, include_srid: false) }
      when MultiLineString
        lines = geom.lines
        io.write_bytes(lines.size.to_u32, fmt)
        lines.each { |l| write_geometry(io, l, bo, fmt, include_srid: false) }
      when MultiPolygon
        polys = geom.polygons
        io.write_bytes(polys.size.to_u32, fmt)
        polys.each { |p| write_geometry(io, p, bo, fmt, include_srid: false) }
      when GeometryCollection
        geoms = geom.geometries
        io.write_bytes(geoms.size.to_u32, fmt)
        geoms.each { |g| write_geometry(io, g, bo, fmt, include_srid: false) }
      end
    end

    private def self.write_ring(io : IO::Memory, ring : Array(Point), fmt : IO::ByteFormat) : Nil
      needs_close = !ring.empty? && ring.first != ring.last
      count = needs_close ? ring.size + 1 : ring.size
      io.write_bytes(count.to_u32, fmt)
      ring.each do |pt|
        io.write_bytes(pt.x, fmt)
        io.write_bytes(pt.y, fmt)
      end
      if needs_close
        io.write_bytes(ring.first.x, fmt)
        io.write_bytes(ring.first.y, fmt)
      end
    end

    private struct Reader
      def initialize(@bytes : Bytes)
        @pos = 0
        @len = @bytes.size
      end

      def read_geometry(inherited_srid : Int32, depth : Int32) : Geometry
        if depth > MAX_NESTING_DEPTH
          raise WKBError.new("WKB nesting depth exceeds maximum (#{MAX_NESTING_DEPTH})")
        end

        ensure_bytes(5)
        bo = @bytes.to_unsafe[@pos]
        @pos += 1
        le = case bo
             when BYTE_ORDER_NDR then true
             when BYTE_ORDER_XDR then false
             else
               raise WKBError.new("Invalid WKB byte order: #{bo}")
             end

        raw_type = read_u32(le)
        has_srid = (raw_type & EWKB_SRID_FLAG) != 0_u32
        has_z = (raw_type & EWKB_Z_FLAG) != 0_u32
        has_m = (raw_type & EWKB_M_FLAG) != 0_u32

        base_type = raw_type & TYPE_MASK
        # Support ISO WKB Z/M/ZM offsets (1000/2000/3000)
        if base_type >= 3000_u32 && base_type < 4000_u32
          has_z = true
          has_m = true
          base_type -= 3000_u32
        elsif base_type >= 2000_u32 && base_type < 3000_u32
          has_m = true
          base_type -= 2000_u32
        elsif base_type >= 1000_u32 && base_type < 2000_u32
          has_z = true
          base_type -= 1000_u32
        end

        srid = inherited_srid
        if has_srid
          ensure_bytes(4)
          srid = read_u32(le).unsafe_as(Int32)
        end

        coord_stride = 2 + (has_z ? 1 : 0) + (has_m ? 1 : 0)
        coord_bytes = coord_stride * 8

        case base_type
        when TYPE_POINT
          pt = read_point_coords(le, coord_stride)
          pt.srid = srid
          pt
        when TYPE_LINESTRING
          count = read_count(le, min_elem_bytes: coord_bytes)
          if count == 0
            LineString.empty(srid: srid)
          elsif count == 1
            raise WKBError.new("WKB LineString cannot have 1 point")
          else
            pts = Array(Point).new(count) { read_point_coords(le, coord_stride) }
            LineString.new(pts, srid: srid)
          end
        when TYPE_POLYGON
          num_rings = read_count(le, min_elem_bytes: 4)
          if num_rings == 0
            Polygon.empty(srid: srid)
          else
            rings = Array(Array(Point)).new(num_rings) do
              rcount = read_count(le, min_elem_bytes: coord_bytes)
              Array(Point).new(rcount) { read_point_coords(le, coord_stride) }
            end
            if rings[0].empty?
              raise WKBError.new("Empty WKB Polygon cannot have holes") if rings.size > 1
              Polygon.empty(srid: srid)
            else
              if rings[0].size < 3
                raise WKBError.new("WKB Polygon exterior ring requires at least 3 points, got #{rings[0].size}")
              end
              holes = rings.size > 1 ? rings[1..] : [] of Array(Point)
              holes.each do |hole|
                if hole.size < 3
                  raise WKBError.new("WKB Polygon hole ring requires at least 3 points, got #{hole.size}")
                end
              end
              Polygon.new(rings[0], holes, srid: srid)
            end
          end
        when TYPE_MULTIPOINT
          count = read_count(le, min_elem_bytes: 5)
          pts = Array(Point).new(count) do
            sub = read_geometry(inherited_srid: srid, depth: depth + 1)
            raise WKBError.new("MultiPoint member must be Point, got #{sub.class}") unless sub.is_a?(Point)
            sub
          end
          MultiPoint.new(pts, srid: srid)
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

      private def ensure_bytes(n : Int32) : Nil
        if n < 0 || @pos + n > @len
          raise WKBError.new("Truncated WKB payload at byte #{@pos} (need #{n}, remaining #{@len - @pos})")
        end
      end

      private def read_u32(le : Bool) : UInt32
        ensure_bytes(4)
        slice = @bytes[@pos, 4]
        @pos += 4
        le ? IO::ByteFormat::LittleEndian.decode(UInt32, slice) : IO::ByteFormat::BigEndian.decode(UInt32, slice)
      end

      private def read_f64(le : Bool) : Float64
        ensure_bytes(8)
        slice = @bytes[@pos, 8]
        @pos += 8
        le ? IO::ByteFormat::LittleEndian.decode(Float64, slice) : IO::ByteFormat::BigEndian.decode(Float64, slice)
      end

      private def read_count(le : Bool, min_elem_bytes : Int32) : Int32
        raw = read_u32(le)
        rem = (@len - @pos).to_u64
        if raw.to_u64 * min_elem_bytes.to_u64 > rem
          raise WKBError.new("WKB element count #{raw} exceeds remaining bytes (#{rem})")
        end
        raw.to_i32
      end

      private def read_point_coords(le : Bool, coord_stride : Int32) : Point
        ensure_bytes(coord_stride * 8)
        x = read_f64(le)
        y = read_f64(le)
        # Skip optional Z / M dimensions
        @pos += (coord_stride - 2) * 8 if coord_stride > 2
        if x.nan? && y.nan?
          Point.empty
        else
          Point.new(x, y)
        end
      end
    end
  end

  abstract class Geometry
    # Decodes a WKB or EWKB binary payload into a `Geometry` (preserving SRID if present).
    def self.from_wkb(bytes : Bytes) : Geometry
      WKB.decode(bytes)
    end

    # Encodes this geometry as standard OGC Little-Endian WKB bytes.
    def to_wkb(little_endian : Bool = true) : Bytes
      WKB.encode(self, ewkb: false, little_endian: little_endian)
    end

    # Encodes this geometry as PostGIS EWKB bytes (including SRID when `srid != 0`).
    def to_ewkb(little_endian : Bool = true) : Bytes
      WKB.encode(self, ewkb: true, little_endian: little_endian)
    end
  end
end
