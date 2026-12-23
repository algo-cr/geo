# geo

Pure-Crystal geospatial engine and R\*-Tree spatial index.

## Features

- **OGC Simple Features geometries:** `Geo::Point`, `Geo::LineString`, `Geo::Polygon` (with interior holes and SIMD/NEON-accelerated point-in-ring edge tables), `Geo::MultiPoint`, `Geo::MultiLineString`, `Geo::MultiPolygon`, `Geo::GeometryCollection`, `Geo::BBox`, `EMPTY` geometries, and SRID metadata.
- **Interchange codecs:**
  - Zero-allocation recursive-descent WKT & PostGIS EWKT (`Geo::Geometry.from_wkt`, `#to_wkt`, `#to_ewkt`)
  - OGC WKB & PostGIS EWKB in NDR (little-endian) and XDR (big-endian), including ISO/EWKB Z/M/ZM support (`Geo::WKB.encode`, `Geo::WKB.decode`, `#to_wkb`, `#to_ewkb`, `Geo::Geometry.from_wkb`)
  - GeoJSON (`Geo::Geometry.from_geojson`, `#to_geojson`)
  - Base32 Geohash (`Geo::Geohash.encode`, `.decode`, `.decode_bbox`)
- **Spatial predicates & measurements:**
  - Planar Euclidean `Geo.distance` and spherical Haversine `Geo.distance_sphere`
  - OGC topological predicates: `contains?`, `within?`, `covers?`, `covered_by?`, `intersects?`, `disjoint?`, `touches?`, `crosses?`, `overlaps?`, `equals?`, `dwithin?`, `is_valid?`
  - Measurements & constructive ops: `area`, `length`, `perimeter`, `centroid`, `envelope`, `convex_hull` (Andrew's monotone chain), and `simplify` (Ramer-Douglas-Peucker)
- **Generic `Geo::RTree(T)` spatial index:**
  - Sort-Tile-Recursive (STR) O(N log N) bulk loader (`RTree.bulk_load`)
  - Dynamic R\*-Tree `insert` and CondenseTree `delete`
  - Cache-local contiguous bounding-box `query`, `query_point`, and branch-and-bound k-nearest-neighbor `nearest`
  - Lock-free concurrent read queries safe under `-Dexecution_context`

## Installation

Add this to your application's `shard.yml`:

```yaml
dependencies:
  geo:
    github: algo-cr/geo
    branch: main
```

Pure Crystal with no native C library dependencies (depends on `algo-cr/rtree` and `algo-cr/geohash`).

## Quick Example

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

MIT
