require "./spec_helper"

describe "Geo spatial predicates, measures, and constructive operations" do
  it "computes Haversine distance_sphere accurately (NYC to London ~5570 km)" do
    nyc = Geo::Point.new(-74.0060, 40.7128)
    london = Geo::Point.new(-0.1276, 51.5074)

    dist_m = Geo.distance_sphere(nyc, london)
    (dist_m / 1000.0).should be_close(5570.22, 1.0)
    Geo.distance_sphere(nyc, nyc).should be_close(0.0, 1e-9)

    # 1 degree along the equator is ~111.195 km
    eq1 = Geo::Point.new(0.0, 0.0)
    eq2 = Geo::Point.new(1.0, 0.0)
    (Geo.distance_sphere(eq1, eq2) / 1000.0).should be_close(111.195, 0.05)

    # Antipodal points (~half circumference)
    anti = Geo.distance_sphere(Geo::Point.new(0.0, 0.0), Geo::Point.new(180.0, 0.0))
    anti.should be_close(Math::PI * Geo::EARTH_RADIUS_METERS, 1.0)

    # Empty returns NaN
    Geo.distance_sphere(Geo::Point.empty, nyc).nan?.should be_true
  end

  it "evaluates polygon containment with holes and boundary points" do
    donut = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (3 3, 7 3, 7 7, 3 7, 3 3))"
    ).as(Geo::Polygon)

    # Inside exterior, outside hole
    Geo.contains?(donut, Geo::Point.new(1.0, 1.0)).should be_true
    Geo.within?(Geo::Point.new(8.5, 5.0), donut).should be_true

    # On exterior boundary & corner: OGC ST_Covers is true, ST_Contains is false
    Geo.covers?(donut, Geo::Point.new(0.0, 5.0)).should be_true
    Geo.covers?(donut, Geo::Point.new(10.0, 10.0)).should be_true
    Geo.covered_by?(Geo::Point.new(0.0, 5.0), donut).should be_true
    Geo.contains?(donut, Geo::Point.new(0.0, 5.0)).should be_false
    Geo.contains?(donut, Geo::Point.new(10.0, 10.0)).should be_false
    Geo.within?(Geo::Point.new(0.0, 5.0), donut).should be_false

    # On hole boundary: ST_Covers is true, ST_Contains is false
    Geo.covers?(donut, Geo::Point.new(3.0, 5.0)).should be_true
    Geo.contains?(donut, Geo::Point.new(3.0, 5.0)).should be_false

    # Strictly inside hole
    Geo.contains?(donut, Geo::Point.new(5.0, 5.0)).should be_false
    Geo.within?(Geo::Point.new(5.0, 5.0), donut).should be_false

    # Completely outside
    Geo.contains?(donut, Geo::Point.new(-1.0, 5.0)).should be_false
    Geo.contains?(donut, Geo::Point.new(12.0, 12.0)).should be_false

    # Area = 10*10 - 4*4 = 84
    Geo.area(donut).should be_close(84.0, 1e-9)
  end

  it "evaluates exact segment, linestring, and polygon intersections and planar distances" do
    # Crossing segments
    l1 = Geo::Geometry.from_wkt("LINESTRING(0 0, 10 10)")
    l2 = Geo::Geometry.from_wkt("LINESTRING(0 10, 10 0)")
    Geo.intersects?(l1, l2).should be_true
    Geo.distance(l1, l2).should be_close(0.0, 1e-9)

    # Parallel disjoint segments
    p1 = Geo::Geometry.from_wkt("LINESTRING(0 0, 10 0)")
    p2 = Geo::Geometry.from_wkt("LINESTRING(0 3, 10 3)")
    Geo.intersects?(p1, p2).should be_false
    Geo.distance(p1, p2).should be_close(3.0, 1e-9)

    # Collinear overlapping and collinear disjoint segments
    c1 = Geo::Geometry.from_wkt("LINESTRING(0 0, 5 0)")
    c2 = Geo::Geometry.from_wkt("LINESTRING(3 0, 8 0)")
    c3 = Geo::Geometry.from_wkt("LINESTRING(6 0, 9 0)")
    Geo.intersects?(c1, c2).should be_true
    Geo.intersects?(c1, c3).should be_false
    Geo.distance(c1, c3).should be_close(1.0, 1e-9)

    # Endpoint touching
    t1 = Geo::Geometry.from_wkt("LINESTRING(0 0, 2 2)")
    t2 = Geo::Geometry.from_wkt("LINESTRING(2 2, 4 0)")
    Geo.intersects?(t1, t2).should be_true

    # Polygon vs LineString and Polygon inside hole
    donut = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (2 2, 8 2, 8 8, 2 8, 2 2))"
    ).as(Geo::Polygon)
    inner_in_hole = Geo::Geometry.from_wkt("POLYGON((4 4, 6 4, 6 6, 4 6, 4 4))").as(Geo::Polygon)
    crossing_line = Geo::Geometry.from_wkt("LINESTRING(-1 5, 11 5)")
    hole_line = Geo::Geometry.from_wkt("LINESTRING(4 4, 6 6)")

    Geo.intersects?(donut, inner_in_hole).should be_false
    Geo.intersects?(donut, hole_line).should be_false
    Geo.intersects?(donut, crossing_line).should be_true
    Geo.distance(Geo::Point.new(0.0, 0.0), Geo::Point.new(3.0, 4.0)).should be_close(5.0, 1e-9)

    # Disjoint polygon distance
    sq_a = Geo::Geometry.from_wkt("POLYGON((0 0, 2 0, 2 2, 0 2, 0 0))")
    sq_b = Geo::Geometry.from_wkt("POLYGON((5 0, 7 0, 7 2, 5 2, 5 0))")
    Geo.distance(sq_a, sq_b).should be_close(3.0, 1e-9)
    Geo.distance(Geo::Point.new(-3.0, 0.0), sq_a).should be_close(3.0, 1e-9)
    Geo.distance(Geo::Point.new(1.0, 1.0), sq_a).should be_close(0.0, 1e-9)
  end

  it "evaluates concave polygon and hole containment accurately (no false positives)" do
    u_poly = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 7 10, 7 4, 3 4, 3 10, 0 10, 0 0))"
    ).as(Geo::Polygon)

    bridge_line = Geo::Geometry.from_wkt("LINESTRING(1 8, 9 8)")
    Geo.contains?(u_poly, bridge_line).should be_false
    Geo.covers?(u_poly, bridge_line).should be_false
    Geo.crosses?(bridge_line, u_poly).should be_true

    notch_poly = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 6 10, 6 4, 4 4, 4 10, 0 10, 0 0))"
    ).as(Geo::Polygon)
    tricky_line = Geo::Geometry.from_wkt("LINESTRING(0.5 8, 6.5 8)")
    Geo.contains?(notch_poly, tricky_line).should be_false
    Geo.covers?(notch_poly, tricky_line).should be_false

    inside_line = Geo::Geometry.from_wkt("LINESTRING(1 2, 9 2)")
    Geo.contains?(u_poly, inside_line).should be_true
    Geo.covers?(u_poly, inside_line).should be_true

    bdy_line = Geo::Geometry.from_wkt("LINESTRING(0 0, 10 0)")
    Geo.covers?(u_poly, bdy_line).should be_true
    Geo.contains?(u_poly, bdy_line).should be_false
    Geo.touches?(bdy_line, u_poly).should be_true

    donut = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (4 4, 6 4, 6 6, 4 6, 4 4))"
    ).as(Geo::Polygon)
    encloses_hole = Geo::Geometry.from_wkt("POLYGON((2 2, 8 2, 8 8, 2 8, 2 2))")
    Geo.contains?(donut, encloses_hole).should be_false
    Geo.covers?(donut, encloses_hole).should be_false

    matching_donut = Geo::Geometry.from_wkt(
      "POLYGON((2 2, 8 2, 8 8, 2 8, 2 2), (4 4, 6 4, 6 6, 4 6, 4 4))"
    )
    Geo.contains?(donut, matching_donut).should be_true
    Geo.covers?(donut, matching_donut).should be_true

    band_poly = Geo::Geometry.from_wkt("POLYGON((1 1, 3 1, 3 9, 1 9, 1 1))")
    Geo.contains?(donut, band_poly).should be_true
    Geo.covers?(donut, band_poly).should be_true
  end

  it "evaluates OGC predicates (touches, crosses, overlaps, disjoint, equals, dwithin) and constructive ops" do
    sq1 = Geo::Geometry.from_wkt("POLYGON((0 0, 4 0, 4 4, 0 4, 0 0))")
    sq2 = Geo::Geometry.from_wkt("POLYGON((4 0, 8 0, 8 4, 4 4, 4 0))")
    sq3 = Geo::Geometry.from_wkt("POLYGON((2 2, 6 2, 6 6, 2 6, 2 2))")
    sq4 = Geo::Geometry.from_wkt("POLYGON((10 10, 12 10, 12 12, 10 12, 10 10))")
    sq1_rev = Geo::Geometry.from_wkt("POLYGON((4 4, 4 0, 0 0, 0 4, 4 4))")

    Geo.touches?(sq1, sq2).should be_true
    Geo.overlaps?(sq1, sq2).should be_false
    Geo.overlaps?(sq1, sq3).should be_true
    Geo.touches?(sq1, sq3).should be_false
    Geo.disjoint?(sq1, sq4).should be_true
    Geo.equals?(sq1, sq1_rev).should be_true
    Geo.dwithin?(Geo::Point.new(0.0, 0.0), Geo::Point.new(3.0, 4.0), 5.0).should be_true
    Geo.dwithin?(Geo::Point.new(0.0, 0.0), Geo::Point.new(3.0, 4.0), 4.9).should be_false

    # Line crosses line & line overlaps line
    l1 = Geo::Geometry.from_wkt("LINESTRING(0 0, 4 4)")
    l2 = Geo::Geometry.from_wkt("LINESTRING(0 4, 4 0)")
    Geo.crosses?(l1, l2).should be_true
    Geo.overlaps?(l1, l2).should be_false

    l3 = Geo::Geometry.from_wkt("LINESTRING(0 0, 4 0)")
    l4 = Geo::Geometry.from_wkt("LINESTRING(2 0, 6 0)")
    Geo.overlaps?(l3, l4).should be_true
    Geo.crosses?(l3, l4).should be_false

    # MultiPoint overlap
    mp1 = Geo::Geometry.from_wkt("MULTIPOINT((0 0), (1 1))")
    mp2 = Geo::Geometry.from_wkt("MULTIPOINT((1 1), (2 2))")
    Geo.overlaps?(mp1, mp2).should be_true
    Geo.touches?(mp1, mp2).should be_false

    # Length, perimeter, centroid, envelope, convex_hull, simplify
    Geo.length(Geo::Geometry.from_wkt("LINESTRING(0 0, 3 4, 3 10)")).should be_close(11.0, 1e-9)
    Geo.perimeter(sq1).should be_close(16.0, 1e-9)
    Geo.centroid(sq1).should eq(Geo::Point.new(2.0, 2.0))
    Geo.equals?(
      Geo.envelope(Geo::Geometry.from_wkt("MULTIPOINT((1 2), (5 7))")),
      Geo::Geometry.from_wkt("POLYGON((1 2, 5 2, 5 7, 1 7, 1 2))")
    ).should be_true
    Geo.envelope(Geo::Point.new(3.0, 4.0)).should eq(Geo::Point.new(3.0, 4.0))
    Geo.envelope(Geo::Geometry.from_wkt("LINESTRING(0 0, 5 0)")).should eq(Geo::Geometry.from_wkt("LINESTRING(0 0, 5 0)"))

    hull = Geo.convex_hull(Geo::Geometry.from_wkt("MULTIPOINT((0 0), (4 0), (2 1), (4 4), (0 4), (2 2))"))
    Geo.equals?(hull, sq1).should be_true

    zigzag = Geo::Geometry.from_wkt("LINESTRING(0 0, 1 0.1, 2 -0.1, 3 0.05, 4 0)")
    simplified = Geo.simplify(zigzag, 0.5).as(Geo::LineString)
    simplified.points.size.should eq(2)
    simplified.points.first.should eq(Geo::Point.new(0.0, 0.0))
    simplified.points.last.should eq(Geo::Point.new(4.0, 0.0))

    # Multi-geometry measures & collections
    mpoly = Geo::Geometry.from_wkt("MULTIPOLYGON(((0 0, 2 0, 2 2, 0 2, 0 0)), ((10 0, 13 0, 13 4, 10 4, 10 0)))")
    Geo.area(mpoly).should be_close(16.0, 1e-9)
    Geo.perimeter(mpoly).should be_close(22.0, 1e-9)
    Geo.centroid(mpoly).x.should be_close((4.0 * 1.0 + 12.0 * 11.5) / 16.0, 1e-9)
  end

  it "validates polygons and multi-polygons accurately with is_valid?" do
    valid_poly = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (1 1, 3 1, 3 3, 1 3, 1 1), (6 6, 8 6, 8 8, 6 8, 6 6))"
    )
    Geo.is_valid?(valid_poly).should be_true
    valid_poly.valid?.should be_true

    # Self-intersecting bowtie polygon
    bowtie = Geo::Geometry.from_wkt("POLYGON((0 0, 10 10, 10 0, 0 10, 0 0))")
    Geo.is_valid?(bowtie).should be_false

    # Hole outside exterior
    bad_hole_out = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (12 12, 15 12, 15 15, 12 15, 12 12))"
    )
    Geo.is_valid?(bad_hole_out).should be_false

    # Overlapping holes
    bad_overlap_holes = Geo::Geometry.from_wkt(
      "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (2 2, 6 2, 6 6, 2 6, 2 2), (4 4, 8 4, 8 8, 4 8, 4 4))"
    )
    Geo.is_valid?(bad_overlap_holes).should be_false

    # Degenerate collapsed collinear ring (zero area)
    collapsed = Geo::Geometry.from_wkt("POLYGON((0 0, 5 0, 10 0, 0 0))")
    Geo.is_valid?(collapsed).should be_false

    # Overlapping MultiPolygon members
    bad_mpoly = Geo::Geometry.from_wkt(
      "MULTIPOLYGON(((0 0, 4 0, 4 4, 0 4, 0 0)), ((2 2, 6 2, 6 6, 2 6, 2 2)))"
    )
    Geo.is_valid?(bad_mpoly).should be_false
  end
end
