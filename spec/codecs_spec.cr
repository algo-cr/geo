require "./spec_helper"

describe "Geo codecs (WKT, EWKT, GeoJSON, WKB, EWKB)" do
  it "round-trips Point, LineString, and Polygon (with holes) via WKT and GeoJSON" do
    pt = Geo::Geometry.from_wkt("POINT(1 2)")
    pt.should eq(Geo::Point.new(1.0, 2.0))
    pt.to_wkt.should eq("POINT(1 2)")
    Geo::Geometry.from_wkt(pt.to_wkt).should eq(pt)
    Geo::Geometry.from_geojson(pt.to_geojson).should eq(pt)

    line = Geo::Geometry.from_wkt("LINESTRING(0 0, 1.5 -2.5, 4 3)")
    line.should eq(Geo::LineString.new([Geo::Point.new(0.0, 0.0), Geo::Point.new(1.5, -2.5), Geo::Point.new(4.0, 3.0)]))
    Geo::Geometry.from_wkt(line.to_wkt).should eq(line)
    Geo::Geometry.from_geojson(line.to_geojson).should eq(line)

    poly_wkt = "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (2 2, 4 2, 4 4, 2 4, 2 2))"
    poly = Geo::Geometry.from_wkt(poly_wkt).as(Geo::Polygon)
    poly.exterior.size.should eq(5)
    poly.holes.size.should eq(1)
    poly.to_wkt.should eq(poly_wkt)
    Geo::Geometry.from_wkt(poly.to_wkt).should eq(poly)
    Geo::Geometry.from_geojson(poly.to_geojson).should eq(poly)
  end

  it "round-trips all 7 OGC types, multi-geometries, EMPTY, and SRID via WKT, GeoJSON, and WKB/EWKB" do
    geoms = [
      Geo::Geometry.from_wkt("POINT EMPTY"),
      Geo::Geometry.from_wkt("LINESTRING EMPTY"),
      Geo::Geometry.from_wkt("POLYGON EMPTY"),
      Geo::Geometry.from_wkt("MULTIPOINT EMPTY"),
      Geo::Geometry.from_wkt("MULTILINESTRING EMPTY"),
      Geo::Geometry.from_wkt("MULTIPOLYGON EMPTY"),
      Geo::Geometry.from_wkt("GEOMETRYCOLLECTION EMPTY"),
      Geo::Geometry.from_wkt("MULTIPOINT((1 2), (3 4))"),
      Geo::Geometry.from_wkt("MULTIPOINT(1 2, 3 4)"),
      Geo::Geometry.from_wkt("MULTILINESTRING((0 0, 1 1), (2 2, 4 2))"),
      Geo::Geometry.from_wkt("MULTIPOLYGON(((0 0, 4 0, 4 4, 0 4, 0 0)), ((10 0, 14 0, 14 4, 10 4, 10 0), (11 1, 13 1, 13 3, 11 3, 11 1)))"),
      Geo::Geometry.from_wkt("GEOMETRYCOLLECTION(POINT(1 2), LINESTRING(0 0, 3 4), POLYGON((0 0, 2 0, 2 2, 0 2, 0 0)))"),
    ]

    geoms.each do |g|
      Geo::Geometry.from_wkt(g.to_wkt).should eq(g)
      Geo::Geometry.from_geojson(g.to_geojson).should eq(g)
      Geo::Geometry.from_wkb(g.to_wkb(little_endian: true)).should eq(g)
      Geo::Geometry.from_wkb(g.to_wkb(little_endian: false)).should eq(g)
    end

    # EWKT & EWKB SRID round-trip (both NDR and XDR)
    pt_srid = Geo::Geometry.from_wkt("SRID=4326;POINT(-74.006 40.7128)")
    pt_srid.srid.should eq(4326)
    pt_srid.to_ewkt.should eq("SRID=4326;POINT(-74.006 40.7128)")

    [true, false].each do |le|
      ewkb = pt_srid.to_ewkb(little_endian: le)
      decoded = Geo::Geometry.from_wkb(ewkb)
      decoded.should eq(pt_srid)
      decoded.srid.should eq(4326)
    end
  end

  it "decodes ISO Z/M/ZM and EWKB Z/M/ZM payloads by projecting to 2D XY" do
    # ISO WKB Point Z (1001), M (2001), ZM (3001)
    [
      {1001_u32, 3},
      {2001_u32, 3},
      {3001_u32, 4},
      {Geo::WKB::TYPE_POINT | Geo::WKB::EWKB_Z_FLAG, 3},
      {Geo::WKB::TYPE_POINT | Geo::WKB::EWKB_M_FLAG, 3},
      {Geo::WKB::TYPE_POINT | Geo::WKB::EWKB_Z_FLAG | Geo::WKB::EWKB_M_FLAG, 4},
    ].each do |type_code, stride|
      io = IO::Memory.new
      io.write_byte(Geo::WKB::BYTE_ORDER_NDR)
      io.write_bytes(type_code, IO::ByteFormat::LittleEndian)
      io.write_bytes(12.5, IO::ByteFormat::LittleEndian)
      io.write_bytes(-34.25, IO::ByteFormat::LittleEndian)
      (stride - 2).times { io.write_bytes(99.0, IO::ByteFormat::LittleEndian) }

      geom = Geo::WKB.decode(io.to_slice).as(Geo::Point)
      geom.x.should eq(12.5)
      geom.y.should eq(-34.25)
    end
  end

  it "handles case-insensitive WKT, extra whitespace, scientific notation, and rejects malformed inputs" do
    pt = Geo::Geometry.from_wkt("  point ( -7.4006e1   4.07128e1 ) ").as(Geo::Point)
    pt.x.should be_close(-74.006, 1e-9)
    pt.y.should be_close(40.7128, 1e-9)

    pt_big_exp = Geo::Geometry.from_wkt("POINT(1.23456789012345678e-30 1e30)").as(Geo::Point)
    pt_big_exp.x.should be_close(1.23456789012345678e-30, 1e-42)
    pt_big_exp.y.should be_close(1e30, 1e18)

    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("POINT(1)") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("POINT(1 2) extra") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("INVALIDGEOM((1 2))") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("SRID=abc;POINT(1 2)") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("LINESTRING(1 2)") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("POLYGON((0 0, 1 1))") }
    expect_raises(Geo::WKTError) { Geo::Geometry.from_wkt("POINT(1e 2)") }

    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson("not json") }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson("[]") }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"Unknown","coordinates":[1,2]})) }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"Point"})) }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"Point","coordinates":[1]})) }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"Point","coordinates":["x","y"]})) }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"LineString","coordinates":[[0,0]]})) }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"Polygon","coordinates":[[[0,0],[1,1]]]})) }
    expect_raises(Geo::GeoJSONError) { Geo::Geometry.from_geojson(%({"type":"GeometryCollection"})) }
  end

  it "rejects malformed, truncated, oversized, and deeply nested WKB payloads cleanly" do
    # Empty & truncated headers
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(Bytes.empty) }
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(Bytes[1_u8, 1_u8, 0_u8]) }
    # Invalid byte order
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(Bytes[9_u8, 1_u8, 0_u8, 0_u8, 0_u8]) }
    # Unknown type
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(Bytes[1_u8, 99_u8, 0_u8, 0_u8, 0_u8]) }

    # Truncated Point coordinates (only 8 of 16 bytes)
    trunc_pt = IO::Memory.new
    trunc_pt.write_byte(1_u8)
    trunc_pt.write_bytes(1_u32, IO::ByteFormat::LittleEndian)
    trunc_pt.write_bytes(1.0, IO::ByteFormat::LittleEndian)
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(trunc_pt.to_slice) }

    # Truncated EWKB SRID
    trunc_srid = IO::Memory.new
    trunc_srid.write_byte(1_u8)
    trunc_srid.write_bytes(1_u32 | Geo::WKB::EWKB_SRID_FLAG, IO::ByteFormat::LittleEndian)
    trunc_srid.write_byte(0_u8)
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(trunc_srid.to_slice) }

    # Huge element count exceeding remaining bytes (OOM guard)
    bad_count = IO::Memory.new
    bad_count.write_byte(1_u8)
    bad_count.write_bytes(2_u32, IO::ByteFormat::LittleEndian) # LineString
    bad_count.write_bytes(100_000_000_u32, IO::ByteFormat::LittleEndian)
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(bad_count.to_slice) }

    # 1-point LineString
    one_pt_line = IO::Memory.new
    one_pt_line.write_byte(1_u8)
    one_pt_line.write_bytes(2_u32, IO::ByteFormat::LittleEndian)
    one_pt_line.write_bytes(1_u32, IO::ByteFormat::LittleEndian)
    one_pt_line.write_bytes(0.0, IO::ByteFormat::LittleEndian)
    one_pt_line.write_bytes(0.0, IO::ByteFormat::LittleEndian)
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(one_pt_line.to_slice) }

    # Polygon ring with only 2 points
    bad_poly = IO::Memory.new
    bad_poly.write_byte(1_u8)
    bad_poly.write_bytes(3_u32, IO::ByteFormat::LittleEndian)
    bad_poly.write_bytes(1_u32, IO::ByteFormat::LittleEndian)
    bad_poly.write_bytes(2_u32, IO::ByteFormat::LittleEndian)
    4.times { bad_poly.write_bytes(0.0, IO::ByteFormat::LittleEndian) }
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(bad_poly.to_slice) }

    # MultiPoint containing a LineString instead of a Point
    bad_mp = IO::Memory.new
    bad_mp.write_byte(1_u8)
    bad_mp.write_bytes(Geo::WKB::TYPE_MULTIPOINT, IO::ByteFormat::LittleEndian)
    bad_mp.write_bytes(1_u32, IO::ByteFormat::LittleEndian)
    bad_mp.write(Geo::LineString.empty.to_wkb)
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(bad_mp.to_slice) }

    # Excessive GeometryCollection nesting depth (> 64)
    nested = IO::Memory.new
    70.times do
      nested.write_byte(1_u8)
      nested.write_bytes(Geo::WKB::TYPE_GEOMETRYCOLLECTION, IO::ByteFormat::LittleEndian)
      nested.write_bytes(1_u32, IO::ByteFormat::LittleEndian)
    end
    nested.write(Geo::Point.new(0.0, 0.0).to_wkb)
    expect_raises(Geo::WKBError) { Geo::Geometry.from_wkb(nested.to_slice) }

    # Every codec error inherits from Geo::Error
    begin
      Geo::Geometry.from_wkb(Bytes.empty)
    rescue ex : Geo::Error
      ex.should be_a(Geo::WKBError)
      ex.should be_a(Geo::ParseError)
    end
  end
end
