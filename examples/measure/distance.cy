-- Prints the distance between two cities along the surface of the Earth, and the direction to set out in. The domain
-- version of `examples/distance.cy`: a `Point` is only made of a latitude and a longitude that exist, and a `Journey`
-- is worked out before anything is printed.
-- A place is a city of the table below or a latitude and a longitude in degrees (`37.57,126.98`, south and west
-- negative). The unit is `km`, `mi` or `nmi`, km when it is left out:
--   cyber examples/measure/distance.cy Seoul Tokyo
--   cyber examples/measure/distance.cy 'New York' London mi
--   cyber examples/measure/distance.cy 37.57,126.98 -33.87,151.21 nmi
--   cyber examples/measure/distance.cy
use math
use os

-- Domain

type Km(float):
    with Ops[`>`]

-- Degrees clockwise from north, from 0 up to 360.
type Bearing(float)

-- A point on the Earth in degrees. Private: `Point.at` turns away the ones that are not on it. Only the table of
-- cities, whose points are known to be right, does without it.
type Point(-lat float, -lon float)

fn Point::at(lat float, lon float) -> ?Point:
    -- Written so that NaN, which passes no comparison, is turned away too.
    if lat >= -90 and lat <= 90 and lon >= -180 and lon <= 180:
        return Point{lat, lon}
    return none

-- The mean radius of the Earth (IUGG). As a sphere, the distances are within about 0.5% of those on the ellipsoid.
const EarthRadius = Km{6371.0088}

-- The distance by the haversine formula, which keeps its digits for places that are close together.
fn (&Point) distance_to(b Point) -> Km:
    lat1, lat2 := math.deg_to_rad(self.lat), math.deg_to_rad(b.lat)
    dlat := lat2 - lat1
    dlon := math.deg_to_rad(b.lon - self.lon)
    h := math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return Km{2 * math.asin(math.sqrt(min(1.0, h))) * EarthRadius.0}

-- The direction to set out in to go to `b` the shortest way.
fn (&Point) bearing_to(b Point) -> Bearing:
    lat1, lat2 := math.deg_to_rad(self.lat), math.deg_to_rad(b.lat)
    dlon := math.deg_to_rad(b.lon - self.lon)
    y := math.sin(dlon) * math.cos(lat2)
    x := math.cos(lat1) * math.sin(lat2) - math.sin(lat1) * math.cos(lat2) * math.cos(dlon)
    deg := math.rad_to_deg(math.atan2(y, x))
    return Bearing{if (deg < 0) deg + 360 else deg}

const Compass = [8]str{'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'}

-- The nearest of the eight points of the compass.
fn (Bearing) compass() -> str:
    return Compass[int(math.round(self.0 / 45)) % 8]

type Place:
    name str
    at Point

type Journey:
    from Place
    to Place
    distance Km
    -- None for a journey that stays where it is: it sets out in no direction.
    heading ?Bearing

fn plan(from Place, to Place) -> Journey:
    distance := from.at.distance_to(to.at)
    heading := if (distance > Km{0}) ?Bearing(from.at.bearing_to(to.at)) else none
    return Journey{from: from, to: to, distance: distance, heading: heading}

type City:
    name str
    at Point

const Cities = [32]City{
    {name: 'Seoul', at: Point{37.5665, 126.9780}},
    {name: 'Busan', at: Point{35.1796, 129.0756}},
    {name: 'Tokyo', at: Point{35.6762, 139.6503}},
    {name: 'Osaka', at: Point{34.6937, 135.5023}},
    {name: 'Beijing', at: Point{39.9042, 116.4074}},
    {name: 'Shanghai', at: Point{31.2304, 121.4737}},
    {name: 'Hong Kong', at: Point{22.3193, 114.1694}},
    {name: 'Singapore', at: Point{1.3521, 103.8198}},
    {name: 'Bangkok', at: Point{13.7563, 100.5018}},
    {name: 'Delhi', at: Point{28.6139, 77.2090}},
    {name: 'Mumbai', at: Point{19.0760, 72.8777}},
    {name: 'Dubai', at: Point{25.2048, 55.2708}},
    {name: 'Istanbul', at: Point{41.0082, 28.9784}},
    {name: 'Moscow', at: Point{55.7558, 37.6173}},
    {name: 'Cairo', at: Point{30.0444, 31.2357}},
    {name: 'Nairobi', at: Point{-1.2921, 36.8219}},
    {name: 'Johannesburg', at: Point{-26.2041, 28.0473}},
    {name: 'Paris', at: Point{48.8566, 2.3522}},
    {name: 'London', at: Point{51.5074, -0.1278}},
    {name: 'Berlin', at: Point{52.5200, 13.4050}},
    {name: 'Madrid', at: Point{40.4168, -3.7038}},
    {name: 'Rome', at: Point{41.9028, 12.4964}},
    {name: 'New York', at: Point{40.7128, -74.0060}},
    {name: 'Chicago', at: Point{41.8781, -87.6298}},
    {name: 'Los Angeles', at: Point{34.0522, -118.2437}},
    {name: 'San Francisco', at: Point{37.7749, -122.4194}},
    {name: 'Toronto', at: Point{43.6532, -79.3832}},
    {name: 'Mexico City', at: Point{19.4326, -99.1332}},
    {name: 'Sao Paulo', at: Point{-23.5505, -46.6333}},
    {name: 'Buenos Aires', at: Point{-34.6037, -58.3816}},
    {name: 'Sydney', at: Point{-33.8688, 151.2093}},
    {name: 'Auckland', at: Point{-36.8485, 174.7633}},
}

type Unit:
    symbol str
    km Km

const Units = [3]Unit{
    {symbol: 'km', km: Km{1.0}},
    {symbol: 'mi', km: Km{1.609344}},
    {symbol: 'nmi', km: Km{1.852}},
}

-- Reading

type InputError error:
    case UnknownCity
    case NotOnEarth
    case UnknownUnit

-- A city of the table in any case, or `lat,lon`.
fn Place::parse(text str) -> InputError!Place:
    t := text.trim()
    if t.contains(','):
        return Place{name: t, at: parse_point(t) ?else return .NotOnEarth}
    for Cities |city|:
        if city.name.lower() == t.lower():
            return Place{name: city.name, at: city.at}
    return .UnknownCity

fn parse_point(text str) -> ?Point:
    parts := text.split(',')
    if parts.len() != 2:
        return none
    lat := float.parse(parts[0].trim()) !else return none
    lon := float.parse(parts[1].trim()) !else return none
    return Point.at(lat, lon)

fn Unit::parse(text str) -> InputError!Unit:
    t := text.trim().lower()
    if t.len() == 0:
        return Units[0]
    for Units |unit|:
        if unit.symbol == t:
            return unit
    return .UnknownUnit

-- Words

fn (&Journey) text(unit Unit) -> str:
    line := '%{self.from.name} to %{self.to.name}: %{(self.distance.0 / unit.km.0).fmt({places: 0, sep: ','})} %{unit.symbol}'
    heading := self.heading ?else return line
    return '%{line}\nSet out heading %{heading.0.fmt({places: 0})}° (%{heading.compass()}).'

fn city_names() -> str:
    names := []str{}
    for Cities |city|:
        names += city.name
    return names.join(', ')

fn explain(err InputError, text str) -> str:
    t := text.trim()
    return switch err:
        case .UnknownCity => '`%{t}` is not a city I know. Give `lat,lon` in degrees, or one of: %{city_names()}.'
        case .NotOnEarth => '`%{t}` is not a latitude from -90 to 90 and a longitude from -180 to 180, such as `37.57,126.98`.'
        case .UnknownUnit => 'Choose the unit `km`, `mi` or `nmi`, found `%{t}`.'

-- Program

-- What `parse` makes of `arg`, or of the input when there is none: at a terminal it asks until the answer is good,
-- and from a pipe the next line decides.
fn read(arg ?str, prompt str, parse Func[fn(str) -> InputError!%T]) -> !?T:
    while:
        text := arg ?else (os.input(prompt)! ?else return none)
        x := parse(text) !else |err|:
            eprint(explain(err, text))
            if arg != none or !os.stdin().is_terminal():
                return none
            continue
        return x

fn main() -> !void:
    args := os.args()[1..]
    if args.len() == 1 or args.len() > 3:
        eprint('Give two places and a unit if not km, such as `Seoul Tokyo mi`, or nothing to be asked for them.')
        os.exit(1)
    from := read(args.get(0), 'From: ', Place.parse)! ?else os.exit(1)
    to := read(args.get(1), 'To: ', Place.parse)! ?else os.exit(1)
    unit_arg := if (args.len() == 2) ?str('') else args.get(2)
    unit := read(unit_arg, 'Unit (km, mi or nmi, Enter for km): ', Unit.parse)! ?else os.exit(1)
    print(plan(from, to).text(unit))
