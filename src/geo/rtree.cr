require "rtree"

module Geo
  # Re-exported generic 2D R*-Tree spatial index from `algo-cr/rtree`.
  #
  # Supports Sort-Tile-Recursive (STR) bulk loading (`RTree.bulk_load`), dynamic
  # `insert` and CondenseTree `delete`, axis-aligned bounding-box `query`,
  # `query_point`, and branch-and-bound k-nearest-neighbor `nearest`. Concurrent
  # read queries on a built tree are lock-free and safe under `-Dexecution_context`.
  #
  # ```
  # sf = Geo::Point.new(-122.4194, 37.7749)
  # nyc = Geo::Point.new(-74.0060, 40.7128)
  #
  # tree = Geo::RTree(String).bulk_load([
  #   {sf.bbox, "San Francisco"},
  #   {nyc.bbox, "New York"},
  # ])
  #
  # tree.query(Geo::BBox.new(-80.0, 35.0, -70.0, 45.0)) # => ["New York"]
  # tree.nearest(-73.98, 40.75, 1).first[0]             # => "New York"
  # ```
  alias RTree = ::RTree
end
