require "./spec_helper"

describe Geo::RTree do
  it "matches brute-force bounding-box queries and k-nearest neighbors on 500 geometries" do
    rng = Random.new(42)
    tree = Geo::RTree(Int32).new(max_entries: 16)
    items = Array({Int32, Geo::BBox}).new(500)

    500.times do |i|
      cx = rng.rand * 200.0 - 100.0
      cy = rng.rand * 200.0 - 100.0
      bb = if i.even?
             Geo::BBox.from_point(cx, cy)
           else
             hw = rng.rand * 3.0
             hh = rng.rand * 3.0
             Geo::BBox.new(cx - hw, cy - hh, cx + hw, cy + hh)
           end
      tree.insert(bb, i)
      items << {i, bb}
    end

    tree.size.should eq(500)
    tree.empty?.should be_false

    iterated = 0
    tree.each { |_, _| iterated += 1 }
    iterated.should eq(500)

    # Verify 30 random bounding-box queries against brute force
    30.times do
      qx1 = rng.rand * 180.0 - 90.0
      qy1 = rng.rand * 180.0 - 90.0
      qw = rng.rand * 40.0
      qh = rng.rand * 40.0
      qbox = Geo::BBox.new(qx1, qy1, qx1 + qw, qy1 + qh)

      expected = items.compact_map { |id, bb| bb.intersects?(qbox) ? id : nil }.sort
      actual = tree.query(qbox).sort
      actual.should eq(expected)
    end

    # Verify point queries against brute force
    15.times do
      px = rng.rand * 180.0 - 90.0
      py = rng.rand * 180.0 - 90.0
      expected = items.compact_map { |id, bb| bb.contains?(px, py) ? id : nil }.sort
      tree.query_point(px, py).sort.should eq(expected)
    end

    # Verify k-NN queries against brute force (including k > 32 heap path)
    [1, 5, 10, 25, 40].each do |k|
      5.times do
        px = rng.rand * 200.0 - 100.0
        py = rng.rand * 200.0 - 100.0

        brute = items.map { |id, bb| {id, bb.min_dist(px, py)} }
          .sort_by { |_, d| d }
          .first(k)
        actual = tree.nearest(px, py, k)

        actual.size.should eq(k)
        k.times do |idx|
          actual[idx][1].should be_close(brute[idx][1], 1e-9)
        end
        actual_ids = actual.map(&.[0]).sort
        kth_dist = brute.last[1]
        all_within = items.select { |_, bb| bb.min_dist(px, py) <= kth_dist + 1e-12 }.map(&.[0])
        actual_ids.each { |id| all_within.should contain(id) }
      end
    end

    # Edge cases
    empty = Geo::RTree(Int32).new
    empty.size.should eq(0)
    empty.empty?.should be_true
    empty.bounds.empty?.should be_true
    empty.query(Geo::BBox.new(0.0, 0.0, 1.0, 1.0)).should be_empty
    empty.nearest(0.0, 0.0, 5).should be_empty
    tree.nearest(0.0, 0.0, 0).should be_empty
    tree.nearest(0.0, 0.0, 600).size.should eq(500)

    tree.clear
    tree.size.should eq(0)
    tree.empty?.should be_true
  end

  it "handles deep multi-level splits (max_entries: 4) and large fanout (max_entries: 40)" do
    [4, 40].each do |fanout|
      rng = Random.new(1337 + fanout)
      tree = Geo::RTree(Int32).new(max_entries: fanout)
      items = Array({Int32, Geo::BBox}).new(250)

      250.times do |i|
        x = rng.rand * 100.0
        y = rng.rand * 100.0
        bb = Geo::BBox.new(x, y, x + rng.rand * 5.0, y + rng.rand * 5.0)
        tree.insert(bb, i)
        items << {i, bb}
      end

      tree.size.should eq(250)

      10.times do
        qbox = Geo::BBox.new(rng.rand * 80.0, rng.rand * 80.0, 100.0, 100.0)
        expected = items.compact_map { |id, bb| bb.intersects?(qbox) ? id : nil }.sort
        tree.query(qbox).sort.should eq(expected)
      end

      nn = tree.nearest(50.0, 50.0, 12)
      brute = items.map { |id, bb| {id, bb.min_dist(50.0, 50.0)} }.sort_by { |_, d| d }.first(12)
      nn.size.should eq(12)
      12.times { |i| nn[i][1].should be_close(brute[i][1], 1e-9) }
    end
  end

  it "supports RTree#delete and RTree.bulk_load (STR) matching brute-force results" do
    rng = Random.new(2026)
    entries = Array({Geo::BBox, Int32}).new(400) do |i|
      cx = rng.rand * 200.0 - 100.0
      cy = rng.rand * 200.0 - 100.0
      bb = Geo::BBox.new(cx, cy, cx + rng.rand * 4.0, cy + rng.rand * 4.0)
      {bb, i}
    end

    tree = Geo::RTree(Int32).bulk_load(entries, max_entries: 8)
    tree.size.should eq(400)

    # Verify STR bulk_load against brute force
    15.times do
      qx = rng.rand * 160.0 - 80.0
      qy = rng.rand * 160.0 - 80.0
      qb = Geo::BBox.new(qx, qy, qx + 25.0, qy + 25.0)
      expected = entries.compact_map { |bb, id| bb.intersects?(qb) ? id : nil }.sort
      tree.query(qb).sort.should eq(expected)
    end

    nn = tree.nearest(0.0, 0.0, 10)
    brute = entries.map { |bb, id| {id, bb.min_dist(0.0, 0.0)} }.sort_by(&.[1]).first(10)
    nn.size.should eq(10)
    10.times { |i| nn[i][1].should be_close(brute[i][1], 1e-9) }

    # Delete half the items (triggering underflows and CondenseTree reinsertions)
    remaining = entries.dup
    200.times do |i|
      bb, id = entries[i * 2]
      tree.delete(bb, id).should be_true
      tree.delete(bb, id).should be_false
    end
    remaining.reject! { |_, id| id.even? }
    tree.size.should eq(200)

    10.times do
      qx = rng.rand * 160.0 - 80.0
      qy = rng.rand * 160.0 - 80.0
      qb = Geo::BBox.new(qx, qy, qx + 35.0, qy + 35.0)
      expected = remaining.compact_map { |bb, id| bb.intersects?(qb) ? id : nil }.sort
      tree.query(qb).sort.should eq(expected)
    end

    # Delete remaining entries down to 0
    remaining.each { |bb, id| tree.delete(bb, id).should be_true }
    tree.size.should eq(0)
    tree.query(Geo::BBox.new(-200.0, -200.0, 200.0, 200.0)).should be_empty
  end

  it "validates constructor and input bounding boxes" do
    expect_raises(ArgumentError) { Geo::RTree(Int32).new(max_entries: 3) }
    tree = Geo::RTree(Int32).new
    expect_raises(ArgumentError) { tree.insert(Geo::BBox.empty, 1) }
    expect_raises(ArgumentError) { tree.insert(Geo::BBox.new(Float64::NAN, 0.0, 1.0, 1.0), 1) }
    expect_raises(ArgumentError) do
      Geo::RTree(Int32).bulk_load([{Geo::BBox.new(0.0, Float64::NAN, 1.0, 1.0), 1}])
    end
    Geo::RTree(Int32).bulk_load([] of {Geo::BBox, Int32}).empty?.should be_true
  end
end
