require "./spec_helper"

describe "Geo geometries & BBox" do
  describe Geo::BBox do
    it "computes intersection, containment, expansion, area, and distance" do
      a = Geo::BBox.new(0.0, 0.0, 10.0, 5.0)
      b = Geo::BBox.new(5.0, 2.0, 15.0, 8.0)
      c = Geo::BBox.new(20.0, 20.0, 25.0, 25.0)

      a.empty?.should be_false
      a.area.should be_close(50.0, 1e-9)
      a.intersects?(b).should be_true
      b.intersects?(a).should be_true
      a.intersects?(c).should be_false
      a.contains?(0.0, 0.0).should be_true
      a.contains?(5.0, 2.5).should be_true
      a.contains?(10.1, 2.5).should be_false
      a.contains_bbox?(Geo::BBox.new(1.0, 1.0, 9.0, 4.0)).should be_true
      a.contains_bbox?(b).should be_false

      merged = a.expand(b)
      merged.should eq(Geo::BBox.new(0.0, 0.0, 15.0, 8.0))
      merged.area.should be_close(120.0, 1e-9)
      a.enlargement(b).should be_close(70.0, 1e-9)

      a.min_dist(5.0, 2.5).should be_close(0.0, 1e-9)
      a.min_dist(13.0, 9.0).should be_close(5.0, 1e-9)
      a.min_dist_sq(13.0, 9.0).should be_close(25.0, 1e-9)
    end

    it "handles empty bounding boxes cleanly" do
      e = Geo::BBox.empty
      box = Geo::BBox.new(0.0, 0.0, 2.0, 2.0)

      e.empty?.should be_true
      e.area.should eq(0.0)
      e.intersects?(box).should be_false
      box.intersects?(e).should be_false
      e.contains?(0.0, 0.0).should be_false
      e.contains_bbox?(box).should be_false
      box.contains_bbox?(e).should be_false
      e.expand(box).should eq(box)
      box.expand(e).should eq(box)
      e.min_dist_sq(0.0, 0.0).should eq(Float64::INFINITY)
    end
  end

  describe "OGC geometry primitives" do
    it "constructs all 7 OGC geometry types with SRID, dimension, bbox, and empty states" do
      pt = Geo::Point.new(1.0, 2.0).with_srid(4326)
      pt.srid.should eq(4326)
      pt.dimension.should eq(0)
      pt.empty?.should be_false
      pt.bbox.should eq(Geo::BBox.from_point(1.0, 2.0))
      pt.to_s.should eq("POINT(1 2)")
      pt.to_ewkt.should eq("SRID=4326;POINT(1 2)")

      Geo::Point.empty.empty?.should be_true
      Geo::Point.empty.bbox.empty?.should be_true
      Geo::Point.empty.should eq(Geo::Point.empty)
      Geo::Point.empty.should_not eq(pt)

      line = Geo::LineString.new([Geo::Point.new(0.0, 0.0), Geo::Point.new(3.0, 4.0)])
      line.dimension.should eq(1)
      line.closed?.should be_false
      line.bbox.should eq(Geo::BBox.new(0.0, 0.0, 3.0, 4.0))

      closed_line = Geo::LineString.new([
        Geo::Point.new(0.0, 0.0),
        Geo::Point.new(2.0, 0.0),
        Geo::Point.new(0.0, 0.0),
      ])
      closed_line.closed?.should be_true

      poly = Geo::Polygon.new([
        Geo::Point.new(0.0, 0.0),
        Geo::Point.new(4.0, 0.0),
        Geo::Point.new(4.0, 4.0),
        Geo::Point.new(0.0, 4.0),
        Geo::Point.new(0.0, 0.0),
      ])
      poly.dimension.should eq(2)
      poly.holes.should be_empty
      poly.bbox.should eq(Geo::BBox.new(0.0, 0.0, 4.0, 4.0))

      mp = Geo::MultiPoint.new([pt, Geo::Point.new(5.0, 6.0)])
      mp.dimension.should eq(0)
      mp.bbox.should eq(Geo::BBox.new(1.0, 2.0, 5.0, 6.0))

      mls = Geo::MultiLineString.new([line])
      mls.dimension.should eq(1)

      mpoly = Geo::MultiPolygon.new([poly])
      mpoly.dimension.should eq(2)

      gc = Geo::GeometryCollection.new([pt.as(Geo::Geometry), line.as(Geo::Geometry), poly.as(Geo::Geometry)])
      gc.dimension.should eq(2)
      gc.empty?.should be_false
      Geo::GeometryCollection.empty.dimension.should eq(-1)
      Geo::GeometryCollection.empty.empty?.should be_true
    end

    it "rejects invalid direct constructor arguments" do
      expect_raises(ArgumentError) { Geo::LineString.new([Geo::Point.new(0.0, 0.0)]) }
      expect_raises(ArgumentError) { Geo::Polygon.new([Geo::Point.new(0.0, 0.0), Geo::Point.new(1.0, 1.0)]) }
      expect_raises(ArgumentError) do
        Geo::Polygon.new([] of Geo::Point, [[Geo::Point.new(0.0, 0.0), Geo::Point.new(1.0, 0.0), Geo::Point.new(0.0, 1.0)]])
      end
      expect_raises(ArgumentError) do
        Geo::Polygon.new(
          [Geo::Point.new(0.0, 0.0), Geo::Point.new(5.0, 0.0), Geo::Point.new(5.0, 5.0), Geo::Point.new(0.0, 0.0)],
          [[Geo::Point.new(1.0, 1.0), Geo::Point.new(2.0, 2.0)]]
        )
      end
    end
  end
end
