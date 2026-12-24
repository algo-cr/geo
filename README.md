# geo

Pure-Crystal geospatial engine and R\*-Tree spatial index.

## Features

- **OGC Simple Features geometries:** `Geo::Point`, `Geo::LineString`, `Geo::Polygon` (with interior holes and SIMD/NEON-accelerated point-in-ring edge tables), `Geo::MultiPoint`, `Geo::MultiLineString`, `Geo::MultiPolygon`, `Geo::GeometryCollection`, `Geo::BBox`, `EMPTY` geometries, and SRID metadata.
- **Interchange codecs:**
  - Zero-allocation recursive-descent WKT & PostGIS EWKT (`Geo::Geometry.from_wkt`, `#to_wkt`, `#to_ewkt`)
  - OGC WKB & PostGIS EWKB in NDR (little-endian) and XDR (big-endian), including ISO/EWKB Z/M/ZM inputs projected to 2D XY (`Geo::WKB.encode`, `Geo::WKB.decode`, `#to_wkb`, `#to_ewkb`, `Geo::Geometry.from_wkb`)
  - GeoJSON (`Geo::Geometry.from_geojson`, `#to_geojson`)
  - Base32 Geohash (`Geo::Geohash.encode`, `.decode`, `.decode_bbox`)
- **Spatial predicates & measurements:**
  - Planar Euclidean `Geo.distance` and spherical Haversine `Geo.distance_sphere`
  - OGC topological predicates: `contains?`, `within?`, `covers?`, `covered_by?`, `intersects?`, `disjoint?`, `touches?`, `crosses?`, `overlaps?`, `equals?`, `dwithin?`, `is_valid?`
  - Measurements & constructive ops: `area`, `length`, `perimeter`, `centroid`, `envelope`, `convex_hull` (Andrew's monotone chain), and `simplify` (Ramer-Douglas-Peucker)
- **Generic `Geo::RTree(T)` spatial index:**
  - Sort-Tile-Recursive (STR) O(N log N) bulk loader (`Geo::RTree.bulk_load`)
  - Dynamic R\*-Tree `insert` and CondenseTree `delete`
  - Cache-local contiguous bounding-box `query`, `query_point`, and branch-and-bound k-nearest-neighbor `nearest`
  - Lock-free concurrent read queries safe under `-Dexecution_context`

## Installation

Add this to your application's `shard.yml`:

```yaml
dependencies:
  geo:
    github: algo-cr/geo
    version: ~> 1.0.0
```

Then run `shards install`. Pure Crystal with no native C library dependencies (depends on `algo-cr/rtree` and `algo-cr/geohash`).

## Quick Start

```crystal
require "geo"

sf = Geo::Geometry.from_wkt("SRID=4326;POINT(-122.4194 37.7749)").as(Geo::Point)
nyc = Geo::Point.new(-74.0060, 40.7128, srid: 4326)

meters = Geo.distance_sphere(sf, nyc)
hash = Geo::Geohash.encode(sf.y, sf.x, precision: 7)
puts "SF -> NYC: #{(meters / 1000.0).round(1)} km (geohash=#{hash})"

# STR bulk-loaded R-Tree spatial index
entries = [
  {sf.bbox, "San Francisco"},
  {nyc.bbox, "New York"},
]
tree = Geo::RTree(String).bulk_load(entries)
puts tree.nearest(-73.98, 40.75, 1) # => [{"New York", ...}]
```

## Usage Examples

### Codecs (WKT / EWKT, WKB / EWKB, GeoJSON)

```crystal
require "geo"

# Parse PostGIS EWKT with SRID metadata
pt = Geo::Geometry.from_wkt("SRID=4326;POINT(-74.006 40.7128)")
pt.srid       # => 4326
pt.to_wkt     # => "POINT(-74.006 40.7128)"
pt.to_ewkt    # => "SRID=4326;POINT(-74.006 40.7128)"
pt.to_geojson # => "{\"type\":\"Point\",\"coordinates\":[-74.006,40.7128]}"

# Round-trip PostGIS EWKB (little-endian NDR or big-endian XDR)
ewkb = pt.to_ewkb(little_endian: true)
decoded = Geo::Geometry.from_wkb(ewkb)
decoded == pt && decoded.srid == 4326 # => true

# Parse GeoJSON
from_json = Geo::Geometry.from_geojson(pt.to_geojson)
from_json == pt # => true
```

### Spatial Predicates, Measurements & Constructive Operations

```crystal
require "geo"

poly = Geo::Geometry.from_wkt(
  "POLYGON((0 0, 10 0, 10 10, 0 10, 0 0), (2 2, 4 2, 4 4, 2 4, 2 2))"
).as(Geo::Polygon)

poly.valid?                                    # => true
Geo.area(poly)                                 # => 96.0
Geo.perimeter(poly)                            # => 48.0
Geo.contains?(poly, Geo::Point.new(1.0, 1.0))  # => true
Geo.contains?(poly, Geo::Point.new(3.0, 3.0))  # => false (inside hole)
Geo.covers?(poly, Geo::Point.new(0.0, 5.0))    # => true (on exterior boundary)
Geo.contains?(poly, Geo::Point.new(0.0, 5.0))  # => false (strict interior only)

# Constructive operations
pts = Geo::MultiPoint.new([
  Geo::Point.new(0.0, 0.0),
  Geo::Point.new(4.0, 0.0),
  Geo::Point.new(2.0, 1.0),
  Geo::Point.new(2.0, 3.0),
])
hull = Geo.convex_hull(pts) # => Polygon triangle covering (0,0), (4,0), (2,3)
Geo.area(hull)              # => 6.0

zigzag = Geo::LineString.new([
  Geo::Point.new(0.0, 0.0),
  Geo::Point.new(5.0, 0.1),
  Geo::Point.new(10.0, 0.0),
])
Geo.simplify(zigzag, 0.5).as(Geo::LineString).points.size # => 2
```

### Error Hierarchy

All codec and geohash errors inherit from `Geo::Error`:

- `Geo::Error` — base error class
  - `Geo::ParseError` — base parsing/decoding error
    - `Geo::WKTError` — invalid WKT / EWKT syntax, SRID, or geometry structure
    - `Geo::WKBError` — truncated, malformed, or excessively nested WKB / EWKB payloads
    - `Geo::GeoJSONError` — invalid GeoJSON or non-finite coordinates
  - `Geo::GeohashError` — invalid geohash coordinates, precision, or Base32 input

## Testing & Benchmarking

```bash
crystal tool format --check src spec bench
crystal spec --verbose
crystal spec -Dexecution_context --verbose
crystal build --release --no-debug -Dexecution_context bench/benchmark.cr -o /tmp/geo-bench
/tmp/geo-bench
/tmp/geo-bench --json
```

## License

MIT — see [LICENSE](LICENSE).
