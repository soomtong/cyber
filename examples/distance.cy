-- Prints the distance between two cities along the surface of the Earth, and the direction to set out in.
-- A place is a city of the table below or a latitude and a longitude in degrees (`37.57,126.98`, south and west
-- negative). The unit is `km`, `mi` or `nmi`, km when it is left out:
--   cyber examples/distance.cy Seoul Tokyo
--   cyber examples/distance.cy 'New York' London mi
--   cyber examples/distance.cy 37.57,126.98 -33.87,151.21 nmi
--   cyber examples/distance.cy
use math
use os

-- The mean radius of the Earth (IUGG). As a sphere, the distances are within about 0.5% of those on the ellipsoid.
const EarthRadiusKm = 6371.0088

-- A place on the Earth in degrees.
type Place:
    name str
    lat  float
    lon  float

const Cities = [32]Place{
    {name: 'Seoul', lat: 37.5665, lon: 126.9780},
    {name: 'Busan', lat: 35.1796, lon: 129.0756},
    {name: 'Tokyo', lat: 35.6762, lon: 139.6503},
    {name: 'Osaka', lat: 34.6937, lon: 135.5023},
    {name: 'Beijing', lat: 39.9042, lon: 116.4074},
    {name: 'Shanghai', lat: 31.2304, lon: 121.4737},
    {name: 'Hong Kong', lat: 22.3193, lon: 114.1694},
    {name: 'Singapore', lat: 1.3521, lon: 103.8198},
    {name: 'Bangkok', lat: 13.7563, lon: 100.5018},
    {name: 'Delhi', lat: 28.6139, lon: 77.2090},
    {name: 'Mumbai', lat: 19.0760, lon: 72.8777},
    {name: 'Dubai', lat: 25.2048, lon: 55.2708},
    {name: 'Istanbul', lat: 41.0082, lon: 28.9784},
    {name: 'Moscow', lat: 55.7558, lon: 37.6173},
    {name: 'Cairo', lat: 30.0444, lon: 31.2357},
    {name: 'Nairobi', lat: -1.2921, lon: 36.8219},
    {name: 'Johannesburg', lat: -26.2041, lon: 28.0473},
    {name: 'Paris', lat: 48.8566, lon: 2.3522},
    {name: 'London', lat: 51.5074, lon: -0.1278},
    {name: 'Berlin', lat: 52.5200, lon: 13.4050},
    {name: 'Madrid', lat: 40.4168, lon: -3.7038},
    {name: 'Rome', lat: 41.9028, lon: 12.4964},
    {name: 'New York', lat: 40.7128, lon: -74.0060},
    {name: 'Chicago', lat: 41.8781, lon: -87.6298},
    {name: 'Los Angeles', lat: 34.0522, lon: -118.2437},
    {name: 'San Francisco', lat: 37.7749, lon: -122.4194},
    {name: 'Toronto', lat: 43.6532, lon: -79.3832},
    {name: 'Mexico City', lat: 19.4326, lon: -99.1332},
    {name: 'Sao Paulo', lat: -23.5505, lon: -46.6333},
    {name: 'Buenos Aires', lat: -34.6037, lon: -58.3816},
    {name: 'Sydney', lat: -33.8688, lon: 151.2093},
    {name: 'Auckland', lat: -36.8485, lon: 174.7633},
}

type Unit:
    symbol str
    km     float

const Units = [3]Unit{
    {symbol: 'km', km: 1.0},
    {symbol: 'mi', km: 1.609344},
    {symbol: 'nmi', km: 1.852},
}

-- The place in `text`: a city of the table in any case, or `lat,lon`. `none` after saying what is wrong with it.
fn parse_place(text str) -> ?Place:
    t := text.trim()
    if t.contains(','):
        return parse_coords(t)
    for Cities |city|:
        if city.name.lower() == t.lower():
            return city
    var names []str = {}
    for Cities |city|:
        names += city.name
    eprint('`%{t}` is not a city I know. Give `lat,lon` in degrees, or one of: %{names.join(', ')}.')
    return none

fn parse_coords(text str) -> ?Place:
    parts := text.split(',')
    if parts.len() == 2:
        lat := float.parse(parts[0].trim()) !else 999.0
        lon := float.parse(parts[1].trim()) !else 999.0
        -- Written so that NaN, which passes no comparison, is turned away too.
        if lat >= -90 and lat <= 90 and lon >= -180 and lon <= 180:
            return Place{name: text, lat: lat, lon: lon}
    eprint('`%{text}` is not a latitude from -90 to 90 and a longitude from -180 to 180, such as `37.57,126.98`.')
    return none

fn parse_unit(text str) -> ?Unit:
    t := text.trim()
    if t.len() == 0:
        return Units[0]
    for Units |unit|:
        if unit.symbol == t.lower():
            return unit
    eprint('Choose the unit `km`, `mi` or `nmi`, found `%{t}`.')
    return none

-- Asks with `prompt` until `parse` takes the answer at a terminal. From a pipe, the next line decides.
fn ask(prompt str, parse Func[fn(str) -> ?%T]) -> !?T:
    while os.input(prompt)! |line|:
        if parse(line) |x|:
            return x
        if !os.stdin().is_terminal():
            return none
    return none

-- The central angle between `a` and `b` in radians, by the haversine formula, which keeps its digits for places
-- that are close together.
fn central_angle(a Place, b Place) -> float:
    lat1, lat2 := math.deg_to_rad(a.lat), math.deg_to_rad(b.lat)
    dlat := lat2 - lat1
    dlon := math.deg_to_rad(b.lon - a.lon)
    h := math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 2 * math.asin(math.sqrt(math.min(1.0, h)))

-- The direction to set out from `a` to go to `b` the shortest way, in degrees clockwise from north.
fn bearing(a Place, b Place) -> float:
    lat1, lat2 := math.deg_to_rad(a.lat), math.deg_to_rad(b.lat)
    dlon := math.deg_to_rad(b.lon - a.lon)
    y := math.sin(dlon) * math.cos(lat2)
    x := math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dlon)
    deg := math.rad_to_deg(math.atan2(y, x))
    return if (deg < 0) deg + 360 else deg

const Compass = [8]str{'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'}

-- The nearest of the eight points of the compass to `deg`.
fn compass(deg float) -> str:
    return Compass[int(math.round(deg / 45)) % 8]

fn main() -> !void:
    args := os.args()[1..]
    if args.len() == 1 or args.len() > 3:
        eprint('Give two places and a unit if not km, such as `Seoul Tokyo mi`, or nothing to be asked for them.')
        os.exit(1)
    asked := args.len() == 0
    from := (if (asked) ask('From: ', parse_place)! else parse_place(args[0])) ?else os.exit(1)
    to := (if (asked) ask('To: ', parse_place)! else parse_place(args[1])) ?else os.exit(1)
    unit_text := if (args.len() == 3) args[2] else ''
    unit := (if (asked) ask('Unit (km, mi or nmi, Enter for km): ', parse_unit)! else parse_unit(unit_text)) ?else os.exit(1)
    dist := central_angle(from, to) * EarthRadiusKm / unit.km
    print('%{from.name} to %{to.name}: %{dist.fmt({places: 0, sep: ','})} %{unit.symbol}')
    if dist > 0:
        deg := bearing(from, to)
        print('Set out heading %{deg.fmt({places: 0})}° (%{compass(deg)}).')
