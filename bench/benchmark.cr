require "json"
require "../src/geo"

struct BenchResult
  include JSON::Serializable

  getter name : String
  getter iterations : Int32
  getter min_ms : Float64
  getter median_ms : Float64
  getter p95_ms : Float64
  getter ops_per_sec : Float64
  getter items_per_sec : Float64
  getter unit : String

  def initialize(
    @name : String,
    @iterations : Int32,
    @min_ms : Float64,
    @median_ms : Float64,
    @p95_ms : Float64,
    @ops_per_sec : Float64,
    @items_per_sec : Float64,
    @unit : String,
  )
  end
end

struct BenchReport
  include JSON::Serializable

  getter shard : String
  getter benchmarks : Array(BenchResult)

  def initialize(@shard : String, @benchmarks : Array(BenchResult))
  end
end

def run_bench(
  name : String,
  items_per_iter : Int64,
  unit : String,
  warmup : Int32 = 2,
  iterations : Int32 = 10,
  &
) : BenchResult
  warmup.times { yield }

  samples = Array(Float64).new(iterations)
  iterations.times do
    t0 = Time.instant
    yield
    samples << (Time.instant - t0).total_milliseconds
  end

  samples.sort!
  min_ms = samples.first
  median_ms = if samples.size.odd?
                samples[samples.size // 2]
              else
                (samples[samples.size // 2 - 1] + samples[samples.size // 2]) / 2.0
              end
  p95_idx = Math.min(samples.size - 1, ((samples.size - 1) * 0.95).ceil.to_i)
  p95_ms = samples[p95_idx]

  safe_median = median_ms > 0.0 ? median_ms : 1e-6
  ops_per_sec = 1000.0 / safe_median
  items_per_sec = items_per_iter.to_f64 * ops_per_sec

  BenchResult.new(
    name: name,
    iterations: iterations,
    min_ms: min_ms.round(3),
    median_ms: median_ms.round(3),
    p95_ms: p95_ms.round(3),
    ops_per_sec: ops_per_sec.round(1),
    items_per_sec: items_per_sec.round(1),
    unit: unit,
  )
end

def emit_report(report : BenchReport, json_mode : Bool) : Nil
  if json_mode
    puts report.to_json
  else
    puts "Benchmark Report: #{report.shard}"
    puts sprintf("%-36s %6s %10s %10s %10s %12s %16s %s",
      "Name", "Iters", "Min(ms)", "Med(ms)", "P95(ms)", "Ops/s", "Throughput", "Unit")
    puts "-" * 116
    report.benchmarks.each do |b|
      puts sprintf("%-36s %6d %10.3f %10.3f %10.3f %12.1f %16.1f %s",
        b.name, b.iterations, b.min_ms, b.median_ms, b.p95_ms, b.ops_per_sec, b.items_per_sec, b.unit)
    end
  end
end

json_mode = ARGV.includes?("--json")
results = [] of BenchResult
sink = 0.0

# --- 1. wkt_parse_50k ---
begin
  wkt_samples = [
    "POINT(-74.0060 40.7128)",
    "LINESTRING(-74.025 40.700, -73.985 40.748, -73.965 40.783, -73.930 40.800)",
    "POLYGON((-74.025 40.700, -73.965 40.700, -73.930 40.800, -73.955 40.820, -74.010 40.760, -74.025 40.700))",
    "SRID=4326;POINT(-122.4194 37.7749)",
  ]
  num_ops = 50_000

  results << run_bench("wkt_parse_50k", num_ops.to_i64, "geoms/s", warmup: 2, iterations: 10) do
    acc = 0.0
    num_ops.times do |i|
      g = Geo::Geometry.from_wkt(wkt_samples[i & 3])
      acc += g.bbox.min_x
    end
    sink += acc
  end
end

# --- 2. wkb_roundtrip_50k ---
begin
  geoms = [
    Geo::Point.new(-74.0060, 40.7128, srid: 4326).as(Geo::Geometry),
    Geo::Geometry.from_wkt("LINESTRING(-74.025 40.700, -73.985 40.748, -73.965 40.783, -73.930 40.800)"),
    Geo::Geometry.from_wkt(
      "POLYGON((-74.025 40.700, -73.965 40.700, -73.930 40.800, -73.955 40.820, -74.010 40.760, -74.025 40.700), " \
      "(-73.982 40.764, -73.958 40.764, -73.949 40.797, -73.973 40.797, -73.982 40.764))"
    ),
    Geo::Geometry.from_wkt("MULTIPOINT((1 2), (3 4), (5 6), (7 8))"),
  ]
  num_ops = 50_000

  results << run_bench("wkb_roundtrip_50k", num_ops.to_i64, "geoms/s", warmup: 2, iterations: 10) do
    acc = 0.0
    num_ops.times do |i|
      bytes = Geo::WKB.encode(geoms[i & 3], ewkb: true)
      decoded = Geo::WKB.decode(bytes)
      acc += decoded.bbox.min_x
    end
    sink += acc
  end
end

# --- 3. point_in_polygon_100k ---
begin
  rng = Random::PCG32.new(42_u64)
  num_ops = 100_000

  pts = Array(Geo::Point).new(num_ops) do
    lon = -74.15 + rng.next_float * 0.35
    lat = 40.62 + rng.next_float * 0.28
    Geo::Point.new(lon, lat)
  end

  geofence = Geo::Geometry.from_wkt(
    "POLYGON((-74.025 40.700, -73.965 40.700, -73.930 40.800, -73.955 40.820, -74.010 40.760, -74.025 40.700), " \
    "(-73.982 40.764, -73.958 40.764, -73.949 40.797, -73.973 40.797, -73.982 40.764))"
  ).as(Geo::Polygon)

  results << run_bench("point_in_polygon_100k", num_ops.to_i64, "checks/s", warmup: 2, iterations: 15) do
    inside_cnt = 0
    num_ops.times do |i|
      inside_cnt += 1 if Geo.contains?(geofence, pts[i])
    end
    raise "Expected points inside geofence" unless inside_cnt > 0
    sink += inside_cnt.to_f64
  end
end

# --- 4. haversine_distance_100k ---
begin
  rng = Random::PCG32.new(99_u64)
  num_ops = 100_000

  pts = Array(Geo::Point).new(num_ops) do
    lon = -74.15 + rng.next_float * 0.35
    lat = 40.62 + rng.next_float * 0.28
    Geo::Point.new(lon, lat)
  end
  city_hall = Geo::Point.new(-74.0060, 40.7128)

  results << run_bench("haversine_distance_100k", num_ops.to_i64, "ops/s", warmup: 2, iterations: 15) do
    dist_sum = 0.0
    num_ops.times do |i|
      dist_sum += Geo.distance_sphere(pts[i], city_hall)
    end
    sink += dist_sum
  end
end

# --- 5. rtree_bulk_load_50k ---
begin
  rng = Random::PCG32.new(2026_u64)
  num_entries = 50_000
  entries = Array({Geo::BBox, Int32}).new(num_entries) do |i|
    cx = rng.next_float * 1000.0 - 500.0
    cy = rng.next_float * 1000.0 - 500.0
    bb = if i.even?
           Geo::BBox.from_point(cx, cy)
         else
           hw = rng.next_float * 2.5
           hh = rng.next_float * 2.5
           Geo::BBox.new(cx - hw, cy - hh, cx + hw, cy + hh)
         end
    {bb, i}
  end

  results << run_bench("rtree_bulk_load_50k", num_entries.to_i64, "entries/s", warmup: 1, iterations: 8) do
    tree = Geo::RTree(Int32).bulk_load(entries, max_entries: 16)
    sink += tree.size.to_f64
  end
end

# --- 6. rtree_window_query_5k & 7. rtree_knn10_2k ---
begin
  rng = Random::PCG32.new(1337_u64)
  num_indexed = 20_000
  entries = Array({Geo::BBox, Int32}).new(num_indexed) do |i|
    cx = rng.next_float * 200.0 - 100.0
    cy = rng.next_float * 200.0 - 100.0
    bb = if i.even?
           Geo::BBox.from_point(cx, cy)
         else
           hw = rng.next_float * 1.5
           hh = rng.next_float * 1.5
           Geo::BBox.new(cx - hw, cy - hh, cx + hw, cy + hh)
         end
    {bb, i}
  end
  tree = Geo::RTree(Int32).bulk_load(entries, max_entries: 16)

  qboxes = Array(Geo::BBox).new(5_000) do
    qx = rng.next_float * 190.0 - 95.0
    qy = rng.next_float * 190.0 - 95.0
    qw = 2.0 + rng.next_float * 8.0
    qh = 2.0 + rng.next_float * 8.0
    Geo::BBox.new(qx, qy, qx + qw, qy + qh)
  end

  results << run_bench("rtree_window_query_5k", qboxes.size.to_i64, "queries/s", warmup: 2, iterations: 12) do
    hits = 0_i64
    qboxes.each do |qb|
      hits += tree.query(qb).size.to_i64
    end
    raise "Expected RTree window query hits" unless hits > 0_i64
    sink += hits.to_f64
  end

  knn_pts = Array({Float64, Float64}).new(2_000) do
    {rng.next_float * 200.0 - 100.0, rng.next_float * 200.0 - 100.0}
  end

  results << run_bench("rtree_knn10_2k", knn_pts.size.to_i64, "queries/s", warmup: 2, iterations: 12) do
    hits = 0_i64
    knn_pts.each do |px, py|
      hits += tree.nearest(px, py, 10).size.to_i64
    end
    raise "Expected RTree kNN hits" unless hits == 20_000_i64
    sink += hits.to_f64
  end
end

raise "Unexpected sink" if sink.nan?
emit_report(BenchReport.new("geo", results), json_mode)
