require "./spec_helper"

describe Geo::Geohash do
  it "matches canonical geohash test vectors and decodes within bounding box accuracy" do
    Geo::Geohash.encode(42.6, -5.6, 5).should eq("ezs42")
    Geo::Geohash.encode(57.64911, 10.40744, 11).should eq("u4pruydqqvj")
    Geo::Geohash.encode(40.7128, -74.0060, 7).should eq("dr5regw")

    # Case-insensitive decoding
    Geo::Geohash.decode("EZS42").should eq(Geo::Geohash.decode("ezs42"))

    coords = [
      {40.7128, -74.0060},
      {51.5074, -0.1276},
      {-33.8688, 151.2093},
      {35.6762, 139.6503},
      {0.0, 0.0},
      {-89.9, 179.9},
      {90.0, 180.0},
      {-90.0, -180.0},
    ]

    coords.each do |lat, lon|
      hash = Geo::Geohash.encode(lat, lon, 9)
      hash.size.should eq(9)
      bbox = Geo::Geohash.decode_bbox(hash)
      bbox.contains?(lon, lat).should be_true

      dlat, dlon = Geo::Geohash.decode(hash)
      (dlat - lat).abs.should be < 1e-4
      (dlon - lon).abs.should be < 1e-4
    end
  end

  it "rejects invalid precision, out-of-range coordinates, NaN, Inf, and invalid characters" do
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(95.0, 0.0) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(-90.1, 0.0) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(0.0, 181.0) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(0.0, -180.1) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(Float64::NAN, 0.0) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(0.0, Float64::NAN) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(Float64::INFINITY, 0.0) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(0.0, 0.0, 0) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.encode(0.0, 0.0, -3) }
    expect_raises(Geo::GeohashError) { Geo::Geohash.decode("") }
    expect_raises(Geo::GeohashError) { Geo::Geohash.decode("invalid!") }
    expect_raises(Geo::GeohashError) { Geo::Geohash.decode("a") } # 'a' is excluded from Base32 geohash
  end
end
