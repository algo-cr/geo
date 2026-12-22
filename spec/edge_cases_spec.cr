require "./spec_helper"

describe "Geo edge cases, property/fuzz tests, and concurrency" do
  describe "degenerate, empty, and self-intersecting polygons" do
    it "handles empty geometries across all predicates, measures, and ops" do
      empties = [
        Geo::Point.empty,
        Geo::LineString.empty,
        Geo::Polygon.empty,
        Geo::MultiPoint.empty,
        Geo::MultiLineString.empty,
        Geo::MultiPolygon.empty,
        Geo::GeometryCollection.empty,
      ]
      sq = Geo::Geometry.from_wkt("POLYGON((0 0, 4 0, 4 4, 0 4, 0 0))")

      empties.each do |e|
        e.empty?.should be_true
        Geo.is_valid?(e).should be_true
        Geo.area(e).should eq(0.0)
        Geo.length(e).should eq(0.0)
        Geo.perimeter(e).should eq(0.0)
        Geo.centroid(e).empty?.should be_true
        Geo.envelope(e).empty?.should be_true
        Geo.convex_hull(e).empty?.should be_true
        Geo.simplify(e, 1.0).empty?.should be_true
        Geo.distance(e, sq).nan?.should be_true
        Geo.distance(sq, e).nan?.should be_true
        Geo.intersects?(e, sq).should be_false
        Geo.disjoint?(e, sq).should be_true
        Geo.contains?(e, sq).should be_false
        Geo.contains?(sq, e).should be_false
        Geo.covers?(sq, e).should be_false
        Geo.touches?(e, sq).should be_false
        Geo.crosses?(e, sq).should be_false
        Geo.overlaps?(e, sq).should be_false
        Geo.dwithin?(e, sq, 100.0).should be_false
        Geo.equals?(e, Geo::Point.empty).should be_true
        Geo.equals?(e, sq).should be_false
      end
    end

    it "handles zero-length edges in rings via exact degenerate fallback without false positives" do
      # Polygon with duplicate consecutive vertices (zero-length edge triggers fallback)
      poly_with_dup = Geo::Polygon.new([
        Geo::Point.new(0.0, 0.0),
        Geo::Point.new(0.0, 0.0),
        Geo::Point.new(10.0, 0.0),
        Geo::Point.new(10.0, 10.0),
        Geo::Point.new(10.0, 10.0),
        Geo::Point.new(0.0, 10.0),
        Geo::Point.new(0.0, 0.0),
      ])

      # Duplicate consecutive vertices make ring topologically invalid per OGC
      Geo.is_valid?(poly_with_dup).should be_false
      # Point-in-polygon fallback still computes accurate interior/boundary/exterior
      Geo.contains?(poly_with_dup, Geo::Point.new(5.0, 5.0)).should be_true
      Geo.covers?(poly_with_dup, Geo::Point.new(0.0, 0.0)).should be_true
      Geo.contains?(poly_with_dup, Geo::Point.new(0.0, 0.0)).should be_false
      Geo.covers?(poly_with_dup, Geo::Point.new(5.0, 0.0)).should be_true
      Geo.contains?(poly_with_dup, Geo::Point.new(15.0, 5.0)).should be_false
      Geo.area(poly_with_dup).should be_close(100.0, 1e-9)
    end

    it "detects self-intersecting, backtracking, and collapsed polygons as invalid" do
      # Figure-8 self-intersection
      fig8 = Geo::Geometry.from_wkt("POLYGON((0 0, 4 4, 4 0, 0 4, 0 0))")
      Geo.is_valid?(fig8).should be_false

      # Backtracking spike (collinear adjacent overlap)
      spike = Geo::Geometry.from_wkt("POLYGON((0 0, 10 0, 5 0, 10 10, 0 10, 0 0))")
      Geo.is_valid?(spike).should be_false

      # Collapsed line string (all identical points)
      degen_line = Geo::LineString.new([Geo::Point.new(2.0, 2.0), Geo::Point.new(2.0, 2.0)])
      Geo.is_valid?(degen_line).should be_false
      Geo.length(degen_line).should eq(0.0)
      Geo.centroid(degen_line).should eq(Geo::Point.new(2.0, 2.0))
    end
  end

  describe "NaN and Infinity coordinates" do
    it "handles NaN and Infinity coordinates safely without crashes" do
      nan_pt = Geo::Point.new(Float64::NAN, 1.0)
      inf_pt = Geo::Point.new(Float64::INFINITY, 0.0)
      ninf_pt = Geo::Point.new(-Float64::INFINITY, 2.0)
      sq = Geo::Geometry.from_wkt("POLYGON((0 0, 10 0, 10 10, 0 10, 0 0))").as(Geo::Polygon)

      nan_pt.valid?.should be_false
      inf_pt.valid?.should be_false
      ninf_pt.valid?.should be_false
      nan_pt.bbox.empty?.should be_true

      Geo.contains?(sq, nan_pt).should be_false
      Geo.covers?(sq, nan_pt).should be_false
      Geo.contains?(sq, inf_pt).should be_false
      Geo.covers?(sq, inf_pt).should be_false
      Geo.intersects?(sq, nan_pt).should be_false
      Geo.intersects?(sq, inf_pt).should be_false
      Geo.dwithin?(sq, nan_pt, 10.0).should be_false
      Geo.dwithin?(sq, Geo::Point.new(1.0, 1.0), Float64::NAN).should be_false
      Geo.dwithin?(sq, Geo::Point.new(1.0, 1.0), Float64::INFINITY).should be_false

      Geo.distance(nan_pt, Geo::Point.new(0.0, 0.0)).nan?.should be_true
      Geo.distance_sphere(nan_pt, Geo::Point.new(0.0, 0.0)).nan?.should be_true
      Geo.distance_sphere(inf_pt, Geo::Point.new(0.0, 0.0)).nan?.should be_true

      Geo.convex_hull(Geo::MultiPoint.new([nan_pt, Geo::Point.new(1.0, 2.0)])).empty?.should be_true
      Geo.convex_hull(Geo::MultiPoint.new([inf_pt, Geo::Point.new(1.0, 2.0)])).empty?.should be_true

      expect_raises(Geo::GeoJSONError) { nan_pt.to_geojson }
      expect_raises(Geo::GeoJSONError) { inf_pt.to_geojson }

      nan_line = Geo::LineString.new([Geo::Point.new(0.0, 0.0), nan_pt])
      nan_line.bbox.empty?.should be_true
      Geo.is_valid?(nan_line).should be_false

      nan_poly = Geo::Polygon.new([
        Geo::Point.new(0.0, 0.0),
        Geo::Point.new(5.0, 0.0),
        nan_pt,
        Geo::Point.new(0.0, 0.0),
      ])
      nan_poly.bbox.empty?.should be_true
      Geo.is_valid?(nan_poly).should be_false

      # BBox with NaN behaves as empty
      nan_bb = Geo::BBox.new(Float64::NAN, 0.0, 1.0, 1.0)
      nan_bb.empty?.should be_true
      nan_bb.intersects?(sq.bbox).should be_false
      nan_bb.contains?(0.5, 0.5).should be_false
      nan_bb.area.should eq(0.0)
    end
  end

  describe "property & fuzz tests" do
    it "satisfies convex hull invariants across 50 random point clouds" do
      rng = Random.new(9001)
      50.times do
        count = 3 + rng.rand(25)
        pts = Array(Geo::Point).new(count) { Geo::Point.new(rng.rand * 200.0 - 100.0, rng.rand * 200.0 - 100.0) }
        mp = Geo::MultiPoint.new(pts)
        hull = Geo.convex_hull(mp)

        Geo.is_valid?(hull).should be_true
        pts.each do |pt|
          Geo.covers?(hull, pt).should be_true
        end
        # Convex hull is idempotent
        Geo.equals?(Geo.convex_hull(hull), hull).should be_true
      end
    end

    it "satisfies OGC spatial predicate algebraic invariants across random geometries" do
      rng = Random.new(7777)
      rects = Array(Geo::Polygon).new(30) do
        x = rng.rand * 20.0
        y = rng.rand * 20.0
        w = 1.0 + rng.rand * 8.0
        h = 1.0 + rng.rand * 8.0
        Geo::Polygon.new([
          Geo::Point.new(x, y),
          Geo::Point.new(x + w, y),
          Geo::Point.new(x + w, y + h),
          Geo::Point.new(x, y + h),
          Geo::Point.new(x, y),
        ])
      end

      rects.each_with_index do |a, i|
        Geo.equals?(a, a).should be_true
        Geo.covers?(a, a).should be_true
        Geo.contains?(a, a).should be_true
        Geo.intersects?(a, a).should be_true
        Geo.disjoint?(a, a).should be_false
        Geo.touches?(a, a).should be_false
        Geo.overlaps?(a, a).should be_false
        Geo.distance(a, a).should be_close(0.0, 1e-9)

        ((i + 1)...rects.size).each do |j|
          b = rects[j]
          inter = Geo.intersects?(a, b)
          Geo.intersects?(b, a).should eq(inter)
          Geo.disjoint?(a, b).should eq(!inter)
          Geo.touches?(a, b).should eq(Geo.touches?(b, a))
          Geo.overlaps?(a, b).should eq(Geo.overlaps?(b, a))
          Geo.equals?(a, b).should eq(Geo.equals?(b, a))
          Geo.within?(a, b).should eq(Geo.contains?(b, a))
          Geo.covered_by?(a, b).should eq(Geo.covers?(b, a))

          if Geo.contains?(a, b)
            Geo.covers?(a, b).should be_true
            inter.should be_true
          end
          if Geo.covers?(a, b)
            inter.should be_true
          end
          if Geo.touches?(a, b)
            inter.should be_true
            Geo.overlaps?(a, b).should be_false
          end

          d_ab = Geo.distance(a, b)
          d_ba = Geo.distance(b, a)
          d_ab.should be_close(d_ba, 1e-9)
          if inter
            d_ab.should be_close(0.0, 1e-9)
          else
            d_ab.should be > 0.0
          end
        end
      end
    end

    it "verifies large STR bulk-loaded R-Tree (3,000 entries) range & kNN accuracy vs brute force" do
      rng = Random.new(202612)
      n = 3_000
      entries = Array({Geo::BBox, Int32}).new(n) do |i|
        cx = rng.rand * 1000.0 - 500.0
        cy = rng.rand * 1000.0 - 500.0
        bb = if i % 3 == 0
               Geo::BBox.from_point(cx, cy)
             else
               hw = rng.rand * 8.0
               hh = rng.rand * 8.0
               Geo::BBox.new(cx - hw, cy - hh, cx + hw, cy + hh)
             end
        {bb, i}
      end

      tree = Geo::RTree(Int32).bulk_load(entries, max_entries: 16)
      tree.size.should eq(n)

      # 100 random range queries
      100.times do
        qx = rng.rand * 950.0 - 500.0
        qy = rng.rand * 950.0 - 500.0
        qb = Geo::BBox.new(qx, qy, qx + rng.rand * 60.0, qy + rng.rand * 60.0)
        expected = entries.compact_map { |bb, id| bb.intersects?(qb) ? id : nil }.sort
        tree.query(qb).sort.should eq(expected)
      end

      # 40 random kNN queries (k = 1, 10, 40)
      [1, 10, 40].each do |k|
        15.times do
          px = rng.rand * 1000.0 - 500.0
          py = rng.rand * 1000.0 - 500.0
          brute = entries.map { |bb, id| {id, bb.min_dist(px, py)} }.sort_by(&.[1]).first(k)
          actual = tree.nearest(px, py, k)
          actual.size.should eq(k)
          k.times { |idx| actual[idx][1].should be_close(brute[idx][1], 1e-9) }
        end
      end
    end
  end

  describe "concurrent thread-safety under -Dexecution_context" do
    it "runs concurrent lock-free R-Tree range, point, and kNN queries across parallel fibers" do
      rng = Random.new(5555)
      n = 2_000
      entries = Array({Geo::BBox, Int32}).new(n) do |i|
        cx = rng.rand * 400.0 - 200.0
        cy = rng.rand * 400.0 - 200.0
        hw = rng.rand * 4.0
        hh = rng.rand * 4.0
        {Geo::BBox.new(cx - hw, cy - hh, cx + hw, cy + hh), i}
      end
      tree = Geo::RTree(Int32).bulk_load(entries, max_entries: 16)

      # Precompute queries and brute-force expected results
      qboxes = Array(Geo::BBox).new(40) do
        qx = rng.rand * 360.0 - 180.0
        qy = rng.rand * 360.0 - 180.0
        Geo::BBox.new(qx, qy, qx + 25.0, qy + 25.0)
      end
      expected_ranges = qboxes.map do |qb|
        entries.compact_map { |bb, id| bb.intersects?(qb) ? id : nil }.sort
      end

      knn_pts = Array({Float64, Float64}).new(20) { {rng.rand * 400.0 - 200.0, rng.rand * 400.0 - 200.0} }
      expected_knn_dists = knn_pts.map do |px, py|
        entries.map { |bb, _| bb.min_dist(px, py) }.sort.first(10)
      end

      workers = 8
      done = Channel(String?).new(workers)

      {% if flag?(:execution_context) %}
        ctx = Fiber::ExecutionContext::Parallel.new("geo-rtree-spec", maximum: 4)
        workers.times do |w|
          ctx.spawn do
            err : String? = nil
            begin
              qboxes.each_with_index do |qb, qi|
                got = tree.query(qb).sort
                if got != expected_ranges[qi]
                  err = "worker #{w} range mismatch at #{qi}"
                  break
                end
              end
              unless err
                knn_pts.each_with_index do |(px, py), ki|
                  got = tree.nearest(px, py, 10)
                  if got.size != 10 || got.each_with_index.any? { |(_, d), idx| (d - expected_knn_dists[ki][idx]).abs > 1e-9 }
                    err = "worker #{w} knn mismatch at #{ki}"
                    break
                  end
                end
              end
            rescue ex
              err = ex.message || ex.class.name
            end
            done.send(err)
          end
        end
      {% else %}
        workers.times do |w|
          spawn do
            err : String? = nil
            begin
              qboxes.each_with_index do |qb, qi|
                got = tree.query(qb).sort
                if got != expected_ranges[qi]
                  err = "worker #{w} range mismatch at #{qi}"
                  break
                end
              end
              unless err
                knn_pts.each_with_index do |(px, py), ki|
                  got = tree.nearest(px, py, 10)
                  if got.size != 10 || got.each_with_index.any? { |(_, d), idx| (d - expected_knn_dists[ki][idx]).abs > 1e-9 }
                    err = "worker #{w} knn mismatch at #{ki}"
                    break
                  end
                end
              end
            rescue ex
              err = ex.message || ex.class.name
            end
            done.send(err)
          end
        end
      {% end %}

      workers.times do
        done.receive.should be_nil
      end
    end

    it "safely initializes shared Polygon edge caches concurrently and coordinates R-Tree writes with Sync::RWLock" do
      # Freshly constructed polygon with hole whose edge caches are lazily built via Atomic CAS
      donut = Geo::Geometry.from_wkt(
        "POLYGON((0 0, 100 0, 100 100, 0 100, 0 0), (30 30, 70 30, 70 70, 30 70, 30 30))"
      ).as(Geo::Polygon)

      rw = Sync::RWLock.new
      tree = Geo::RTree(Int32).new(max_entries: 16)
      workers = 8
      done = Channel(Bool).new(workers)

      {% if flag?(:execution_context) %}
        ctx = Fiber::ExecutionContext::Parallel.new("geo-sync-spec", maximum: 4)
        workers.times do |w|
          ctx.spawn do
            ok = true
            200.times do |i|
              # Concurrent lazy Polygon edge-table queries
              ok &&= Geo.contains?(donut, Geo::Point.new(10.0 + (i % 15), 10.0 + (w % 15)))
              ok &&= !Geo.contains?(donut, Geo::Point.new(50.0, 50.0))
              ok &&= Geo.covers?(donut, Geo::Point.new(30.0, 50.0))

              if i % 10 == 0
                rw.write do
                  id = w * 1000 + i
                  tree.insert(Geo::BBox.from_point(w.to_f64, i.to_f64), id)
                end
              else
                rw.read do
                  _ = tree.query(Geo::BBox.new(0.0, 0.0, 10.0, 200.0))
                  _ = tree.nearest(w.to_f64, i.to_f64, 5)
                end
              end
            end
            done.send(ok)
          end
        end
      {% else %}
        workers.times do |w|
          spawn do
            ok = true
            200.times do |i|
              ok &&= Geo.contains?(donut, Geo::Point.new(10.0 + (i % 15), 10.0 + (w % 15)))
              ok &&= !Geo.contains?(donut, Geo::Point.new(50.0, 50.0))
              ok &&= Geo.covers?(donut, Geo::Point.new(30.0, 50.0))

              if i % 10 == 0
                rw.write do
                  id = w * 1000 + i
                  tree.insert(Geo::BBox.from_point(w.to_f64, i.to_f64), id)
                end
              else
                rw.read do
                  _ = tree.query(Geo::BBox.new(0.0, 0.0, 10.0, 200.0))
                  _ = tree.nearest(w.to_f64, i.to_f64, 5)
                end
              end
            end
            done.send(ok)
          end
        end
      {% end %}

      workers.times do
        done.receive.should be_true
      end
      tree.size.should eq(workers * 20)
    end
  end
end
