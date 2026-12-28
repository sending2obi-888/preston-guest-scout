/**
 * Shared Natural-Language Vehicle Criteria Parser & Strict Specification Matcher.
 *
 * Understands shorthand and multi-sentence natural language vehicle queries such as:
 *   "Ford F150. 6.5ft bed. XLT."
 *   "Used 2022-2024 Ford F-250 Lariat Crew Cab 6.75ft bed diesel under $65k"
 *   "New Ford Bronco Badlands 4x4"
 * and enforces strict matching on every parsed structural criterion (Make, Model,
 * Trim with word boundaries, Bed Length, Cab Style, Engine/Fuel, Year, Price,
 * Mileage, Condition, Drivetrain, Exterior Color, Dealership Location, and
 * explicit Equipment/Package codes).
 */

export const KNOWN_MAKES = [
  { canonical: 'Ford', aliases: ['ford'] },
  { canonical: 'Lincoln', aliases: ['lincoln'] },
  { canonical: 'Hyundai', aliases: ['hyundai'] },
  { canonical: 'Mazda', aliases: ['mazda'] },
  { canonical: 'Nissan', aliases: ['nissan'] },
  { canonical: 'Chevrolet', aliases: ['chevrolet', 'chevy'] },
  { canonical: 'Jeep', aliases: ['jeep'] },
  { canonical: 'Ram', aliases: ['ram'] },
  { canonical: 'Dodge', aliases: ['dodge'] },
  { canonical: 'Chrysler', aliases: ['chrysler'] },
  { canonical: 'Toyota', aliases: ['toyota'] },
  { canonical: 'Honda', aliases: ['honda'] },
  { canonical: 'GMC', aliases: ['gmc'] },
  { canonical: 'Kia', aliases: ['kia'] },
  { canonical: 'Subaru', aliases: ['subaru'] },
  { canonical: 'Genesis', aliases: ['genesis'] },
  { canonical: 'Volkswagen', aliases: ['volkswagen', 'vw'] },
  { canonical: 'BMW', aliases: ['bmw'] },
  { canonical: 'Mercedes-Benz', aliases: ['mercedes-benz', 'mercedes'] },
  { canonical: 'Audi', aliases: ['audi'] },
  { canonical: 'Lexus', aliases: ['lexus'] },
  { canonical: 'Cadillac', aliases: ['cadillac'] },
  { canonical: 'Buick', aliases: ['buick'] },
  { canonical: 'Acura', aliases: ['acura'] },
  { canonical: 'INFINITI', aliases: ['infiniti'] },
  { canonical: 'Volvo', aliases: ['volvo'] },
];

export const LOCATION_KEYWORDS = [
  'millsboro',
  'boulevard ford',
  'boulevard lincoln',
  'lewes',
  'georgetown',
  'hurlock',
  'pittsville',
  'aberdeen',
  'denton',
  'keller',
  'dover',
  'randallstown',
  'wilmington',
  'easton',
  'snow hill',
  'salisbury',
];

/**
 * Ordered longest/most-specific first so "Bronco Sport" matches before "Bronco",
 * "F-150 Lightning" before "F-150", "Grand Cherokee L" before "Grand Cherokee"
 * before "Cherokee", "CX-50" before "CX-5", etc.
 */
const MODEL_PATTERNS = [
  // Ford
  { make: 'Ford', model: 'F-150 Lightning', regex: /\bf[\s+-]*150\s+lightning\b/i },
  { make: 'Ford', model: 'F-150', regex: /\bf[\s+-]*150\b/i },
  {
    make: 'Ford',
    model: 'F-250',
    regex: /\b(?:super\s+duty\s+)?f[\s+-]*250(?:\s+super\s+duty|\s+srw|\s+drw)?\b/i,
  },
  {
    make: 'Ford',
    model: 'F-350',
    regex: /\b(?:super\s+duty\s+)?f[\s+-]*350(?:\s+super\s+duty|\s+srw|\s+drw)?\b/i,
  },
  {
    make: 'Ford',
    model: 'F-450',
    regex: /\b(?:super\s+duty\s+)?f[\s+-]*450(?:\s+drw|\s+srw)?\b/i,
  },
  {
    make: 'Ford',
    model: 'F-550',
    regex: /\b(?:super\s+duty\s+)?f[\s+-]*550(?:\s+drw|\s+srw)?\b/i,
  },
  { make: 'Ford', model: 'Bronco Sport', regex: /\bbronco\s+sport\b/i },
  { make: 'Ford', model: 'Bronco', regex: /\bbronco\b/i },
  { make: 'Ford', model: 'Expedition Max', regex: /\bexpedition\s+max\b/i },
  { make: 'Ford', model: 'Expedition', regex: /\bexpedition\b/i },
  { make: 'Ford', model: 'Mustang Mach-E', regex: /\b(?:mustang\s+)?mach[\s-]*e\b/i },
  { make: 'Ford', model: 'Mustang', regex: /\bmustang\b/i },
  { make: 'Ford', model: 'Explorer', regex: /\bexplorer\b/i },
  { make: 'Ford', model: 'Escape', regex: /\bescape\b/i },
  { make: 'Ford', model: 'Edge', regex: /\bedge\b/i },
  { make: 'Ford', model: 'Maverick', regex: /\bmaverick\b/i },
  { make: 'Ford', model: 'Ranger', regex: /\branger\b/i },
  { make: 'Ford', model: 'Transit', regex: /\btransit\b/i },
  { make: 'Ford', model: 'EcoSport', regex: /\becosport\b/i },
  { make: 'Ford', model: 'Fusion', regex: /\bfusion\b/i },

  // Lincoln
  { make: 'Lincoln', model: 'Navigator L', regex: /\bnavigator\s+l\b/i },
  { make: 'Lincoln', model: 'Navigator', regex: /\bnavigator\b/i },
  { make: 'Lincoln', model: 'Aviator', regex: /\baviator\b/i },
  { make: 'Lincoln', model: 'Nautilus', regex: /\bnautilus\b/i },
  { make: 'Lincoln', model: 'Corsair', regex: /\bcorsair\b/i },
  { make: 'Lincoln', model: 'Continental', regex: /\bcontinental\b/i },
  { make: 'Lincoln', model: 'MKZ', regex: /\bmkz\b/i },
  { make: 'Lincoln', model: 'MKX', regex: /\bmkx\b/i },
  { make: 'Lincoln', model: 'MKC', regex: /\bmkc\b/i },
  { make: 'Lincoln', model: 'MKT', regex: /\bmkt\b/i },

  // Chevrolet
  { make: 'Chevrolet', model: 'Silverado 3500HD', regex: /\bsilverado\s*3500(?:\s*hd)?\b/i },
  { make: 'Chevrolet', model: 'Silverado 2500 HD', regex: /\bsilverado\s*2500(?:\s*hd)?\b/i },
  { make: 'Chevrolet', model: 'Silverado 1500', regex: /\bsilverado(?:\s*1500)?\b/i },
  { make: 'Chevrolet', model: 'Equinox EV', regex: /\bequinox\s+ev\b/i },
  { make: 'Chevrolet', model: 'Equinox', regex: /\bequinox\b/i },
  { make: 'Chevrolet', model: 'Colorado', regex: /\bcolorado\b/i },
  { make: 'Chevrolet', model: 'Suburban', regex: /\bsuburban\b/i },
  { make: 'Chevrolet', model: 'Tahoe', regex: /\btahoe\b/i },
  { make: 'Chevrolet', model: 'Traverse', regex: /\btraverse\b/i },
  { make: 'Chevrolet', model: 'Trailblazer', regex: /\btrailblazer\b/i },
  { make: 'Chevrolet', model: 'Blazer', regex: /\bblazer\b/i },
  { make: 'Chevrolet', model: 'Trax', regex: /\btrax\b/i },
  { make: 'Chevrolet', model: 'Corvette', regex: /\bcorvette\b/i },
  { make: 'Chevrolet', model: 'Malibu', regex: /\bmalibu\b/i },

  // GMC
  { make: 'GMC', model: 'Sierra 3500HD', regex: /\bsierra\s*3500(?:\s*hd)?\b/i },
  { make: 'GMC', model: 'Sierra 2500HD', regex: /\bsierra\s*2500(?:\s*hd)?\b/i },
  { make: 'GMC', model: 'Sierra 1500', regex: /\bsierra(?:\s*1500)?\b/i },
  { make: 'GMC', model: 'Yukon XL', regex: /\byukon\s+xl\b/i },
  { make: 'GMC', model: 'Yukon', regex: /\byukon\b/i },
  { make: 'GMC', model: 'Acadia', regex: /\bacadia\b/i },
  { make: 'GMC', model: 'Terrain', regex: /\bterrain\b/i },
  { make: 'GMC', model: 'Canyon', regex: /\bcanyon\b/i },

  // Ram
  { make: 'Ram', model: '3500', regex: /\bram\s*3500\b/i },
  { make: 'Ram', model: '2500', regex: /\bram\s*2500\b/i },
  { make: 'Ram', model: '1500', regex: /\bram\s*1500\b/i },
  { make: 'Ram', model: 'ProMaster', regex: /\bpromaster\b/i },

  // Jeep
  { make: 'Jeep', model: 'Grand Cherokee L', regex: /\bgrand\s+cherokee\s+l\b/i },
  { make: 'Jeep', model: 'Grand Cherokee', regex: /\bgrand\s+cherokee\b/i },
  { make: 'Jeep', model: 'Cherokee', regex: /\bcherokee\b/i },
  { make: 'Jeep', model: 'Grand Wagoneer L', regex: /\bgrand\s+wagoneer\s+l\b/i },
  { make: 'Jeep', model: 'Grand Wagoneer', regex: /\bgrand\s+wagoneer\b/i },
  { make: 'Jeep', model: 'Wagoneer', regex: /\bwagoneer\b/i },
  { make: 'Jeep', model: 'Wrangler', regex: /\bwrangler\b/i },
  { make: 'Jeep', model: 'Gladiator', regex: /\bgladiator\b/i },
  { make: 'Jeep', model: 'Compass', regex: /\bcompass\b/i },
  { make: 'Jeep', model: 'Renegade', regex: /\brenegade\b/i },

  // Hyundai
  { make: 'Hyundai', model: 'Santa Cruz', regex: /\bsanta\s*cruz\b/i },
  { make: 'Hyundai', model: 'Santa Fe', regex: /\bsanta\s+fe\b/i },
  { make: 'Hyundai', model: 'Palisade', regex: /\bpalisade\b/i },
  { make: 'Hyundai', model: 'Tucson', regex: /\btucson\b/i },
  { make: 'Hyundai', model: 'Kona', regex: /\bkona\b/i },
  { make: 'Hyundai', model: 'Elantra', regex: /\belantra\b/i },
  { make: 'Hyundai', model: 'Sonata', regex: /\bsonata\b/i },
  { make: 'Hyundai', model: 'Venue', regex: /\bvenue\b/i },
  { make: 'Hyundai', model: 'IONIQ 5', regex: /\bioniq\s*5\b/i },
  { make: 'Hyundai', model: 'IONIQ 6', regex: /\bioniq\s*6\b/i },

  // Mazda
  { make: 'Mazda', model: 'CX-90', regex: /\bcx[\s-]*90\b/i },
  { make: 'Mazda', model: 'CX-70', regex: /\bcx[\s-]*70\b/i },
  { make: 'Mazda', model: 'CX-50', regex: /\bcx[\s-]*50\b/i },
  { make: 'Mazda', model: 'CX-30', regex: /\bcx[\s-]*30\b/i },
  { make: 'Mazda', model: 'CX-5', regex: /\bcx[\s-]*5\b/i },
  { make: 'Mazda', model: 'MX-5 Miata', regex: /\b(?:mx[\s-]*5(?:\s+miata)?|miata)\b/i },
  { make: 'Mazda', model: 'Mazda3', regex: /\bmazda\s*3\b/i },

  // Toyota
  { make: 'Toyota', model: 'Grand Highlander', regex: /\bgrand\s+highlander\b/i },
  { make: 'Toyota', model: 'Highlander', regex: /\bhighlander\b/i },
  { make: 'Toyota', model: 'Corolla Cross', regex: /\bcorolla\s+cross\b/i },
  { make: 'Toyota', model: 'Corolla', regex: /\bcorolla\b/i },
  { make: 'Toyota', model: 'RAV4', regex: /\brav[\s-]*4\b/i },
  { make: 'Toyota', model: '4Runner', regex: /\b4[\s-]*runner\b/i },
  { make: 'Toyota', model: 'Land Cruiser', regex: /\bland\s+cruiser\b/i },
  { make: 'Toyota', model: 'Tacoma', regex: /\btacoma\b/i },
  { make: 'Toyota', model: 'Tundra', regex: /\btundra\b/i },
  { make: 'Toyota', model: 'Camry', regex: /\bcamry\b/i },
  { make: 'Toyota', model: 'Sienna', regex: /\bsienna\b/i },
  { make: 'Toyota', model: 'Prius', regex: /\bprius\b/i },

  // Honda
  { make: 'Honda', model: 'CR-V', regex: /\bcr[\s-]*v\b/i },
  { make: 'Honda', model: 'HR-V', regex: /\bhr[\s-]*v\b/i },
  { make: 'Honda', model: 'Pilot', regex: /\bpilot\b/i },
  { make: 'Honda', model: 'Passport', regex: /\bpassport\b/i },
  { make: 'Honda', model: 'Prologue', regex: /\bprologue\b/i },
  { make: 'Honda', model: 'Odyssey', regex: /\bodyssey\b/i },
  { make: 'Honda', model: 'Ridgeline', regex: /\bridgeline\b/i },
  { make: 'Honda', model: 'Accord', regex: /\baccord\b/i },
  { make: 'Honda', model: 'Civic', regex: /\bcivic\b/i },

  // Nissan
  { make: 'Nissan', model: 'Pathfinder', regex: /\bpathfinder\b/i },
  { make: 'Nissan', model: 'Rogue', regex: /\brogue\b/i },
  { make: 'Nissan', model: 'Murano', regex: /\bmurano\b/i },
  { make: 'Nissan', model: 'Armada', regex: /\barmada\b/i },
  { make: 'Nissan', model: 'Frontier', regex: /\bfrontier\b/i },
  { make: 'Nissan', model: 'Titan', regex: /\btitan\b/i },
  { make: 'Nissan', model: 'Altima', regex: /\baltima\b/i },
  { make: 'Nissan', model: 'Sentra', regex: /\bsentra\b/i },
  { make: 'Nissan', model: 'Kicks', regex: /\bkicks\b/i },

  // Kia / Subaru / Dodge / Chrysler
  { make: 'Kia', model: 'Telluride', regex: /\btelluride\b/i },
  { make: 'Kia', model: 'Sorento', regex: /\bsorento\b/i },
  { make: 'Kia', model: 'Sportage', regex: /\bsportage\b/i },
  { make: 'Kia', model: 'Carnival', regex: /\bcarnival\b/i },
  { make: 'Kia', model: 'K5', regex: /\bk5\b/i },
  { make: 'Kia', model: 'EV9', regex: /\bev9\b/i },
  { make: 'Kia', model: 'EV6', regex: /\bev6\b/i },
  { make: 'Subaru', model: 'Outback', regex: /\boutback\b/i },
  { make: 'Subaru', model: 'Forester', regex: /\bforester\b/i },
  { make: 'Subaru', model: 'Crosstrek', regex: /\bcrosstrek\b/i },
  { make: 'Subaru', model: 'Ascent', regex: /\bascent\b/i },
  { make: 'Subaru', model: 'WRX', regex: /\bwrx\b/i },
  { make: 'Dodge', model: 'Durango', regex: /\bdurango\b/i },
  { make: 'Dodge', model: 'Charger', regex: /\bcharger\b/i },
  { make: 'Dodge', model: 'Challenger', regex: /\bchallenger\b/i },
  { make: 'Dodge', model: 'Hornet', regex: /\bhornet\b/i },
  { make: 'Chrysler', model: 'Pacifica', regex: /\bpacifica\b/i },
];

/**
 * Multi-word trims BEFORE single-word trims so e.g. "King Ranch", "Big Bend",
 * "ST-Line", "Raptor R", "Black Label", "Premiere III", "Reserve II" match before shorter tokens.
 */
const TRIM_PATTERNS = [
  { canonical: 'King Ranch', regex: /\bking\s+ranch\b/i },
  { canonical: 'Black Label', regex: /\bblack\s+label\b/i },
  {
    canonical: 'Premiere III',
    regex: /\bpremiere?[\s-]+(?:iii|3)\b(?![.\d\w-])/i,
  },
  {
    canonical: 'Premiere II',
    regex: /\bpremiere?[\s-]+(?:ii|2)\b(?![.\d\w-])/i,
  },
  {
    canonical: 'Premiere I',
    regex: /\bpremiere?[\s-]+(?:i|1)\b(?![.\d\w-])/i,
  },
  {
    canonical: 'Reserve III',
    regex: /\breserve[\s-]+(?:iii|3)\b(?![.\d\w-])/i,
  },
  {
    canonical: 'Reserve II',
    regex: /\breserve[\s-]+(?:ii|2)\b(?![.\d\w-])/i,
  },
  {
    canonical: 'Reserve I',
    regex: /\breserve[\s-]+(?:i|1)\b(?![.\d\w-])/i,
  },
  { canonical: 'Big Bend', regex: /\bbig\s+bend\b/i },
  { canonical: 'Outer Banks', regex: /\bouter\s+banks\b/i },
  { canonical: 'Heritage Edition', regex: /\bheritage\s+edition\b/i },
  { canonical: 'Raptor R', regex: /\braptor\s+r\b/i },
  { canonical: 'Dark Horse', regex: /\bdark\s+horse\b/i },
  { canonical: 'GT Premium', regex: /\bgt\s+premium\b/i },
  { canonical: 'EcoBoost Premium', regex: /\becoboost\s+premium\b/i },
  { canonical: 'ST-Line Elite', regex: /\bst[\s-]+line\s+elite\b/i },
  { canonical: 'ST-Line Select', regex: /\bst[\s-]+line\s+select\b/i },
  { canonical: 'ST-Line', regex: /\bst[\s-]+line\b/i },
  { canonical: 'High Country', regex: /\bhigh\s+country\b/i },
  { canonical: 'Custom Trail Boss', regex: /\bcustom\s+trail\s+boss\b/i },
  { canonical: 'LT Trail Boss', regex: /\blt\s+trail\s+boss\b/i },
  { canonical: 'Denali Ultimate', regex: /\bdenali\s+ultimate\b/i },
  { canonical: 'Big Horn', regex: /\bbig\s+horn\b/i },
  { canonical: 'Lone Star', regex: /\blone\s+star\b/i },
  { canonical: 'Rubicon X', regex: /\brubicon\s+x\b/i },
  { canonical: 'Summit Reserve', regex: /\bsummit\s+reserve\b/i },
  { canonical: 'TRD Pro', regex: /\btrd\s+pro\b/i },
  { canonical: 'TRD Off-Road', regex: /\btrd\s+off[\s-]*road\b/i },
  { canonical: 'TRD Sport', regex: /\btrd\s+sport\b/i },
  { canonical: '1794 Edition', regex: /\b1794(?:\s+edition)?\b/i },
  { canonical: 'Carbon Edition', regex: /\bcarbon\s+edition\b/i },
  { canonical: 'Black Edition', regex: /\bblack\s+edition\b/i },
  { canonical: 'TrailSport Elite', regex: /\btrail\s*sport\s+elite\b/i },
  { canonical: 'TrailSport', regex: /\btrail\s*sport\b/i },
  { canonical: 'N Line', regex: /\bn[\s-]+line\b/i },
  { canonical: 'Badlands', regex: /\bbadlands\b/i },
  { canonical: 'Wildtrak', regex: /\bwildtrak\b/i },
  { canonical: 'Everglades', regex: /\beverglades\b/i },
  { canonical: 'Platinum', regex: /\bplatinum\b/i },
  { canonical: 'Lariat', regex: /\blariat\b/i },
  { canonical: 'Tremor', regex: /\btremor\b/i },
  { canonical: 'Raptor', regex: /\braptor\b/i },
  { canonical: 'XLT', regex: /\bxlt\b/i },
  { canonical: 'STX', regex: /\bstx\b/i },
  { canonical: 'XL', regex: /\bxl\b/i },
  { canonical: 'Reserve', regex: /\breserve\b/i },
  { canonical: 'Premiere', regex: /\bpremiere\b/i },
  { canonical: 'Premier', regex: /\bpremier\b/i },
  { canonical: 'Titanium', regex: /\btitanium\b/i },
  { canonical: 'Limited', regex: /\blimited\b/i },
  { canonical: 'Calligraphy', regex: /\bcalligraphy\b/i },
  { canonical: 'XRT', regex: /\bxrt\b/i },
  { canonical: 'SEL', regex: /\bsel\b/i },
  { canonical: 'SE', regex: /\bse\b/i },
  { canonical: 'LTZ', regex: /\bltz\b/i },
  { canonical: 'RST', regex: /\brst\b/i },
  { canonical: 'ZR2', regex: /\bzr2\b/i },
  { canonical: 'Z71', regex: /\bz71\b/i },
  { canonical: 'AT4X', regex: /\bat4x\b/i },
  { canonical: 'AT4', regex: /\bat4\b/i },
  { canonical: 'Denali', regex: /\bdenali\b/i },
  { canonical: 'SLT', regex: /\bslt\b/i },
  { canonical: 'SLE', regex: /\bsle\b/i },
  { canonical: 'Elevation', regex: /\belevation\b/i },
  { canonical: 'Laramie', regex: /\blaramie\b/i },
  { canonical: 'Rebel', regex: /\brebel\b/i },
  { canonical: 'Tradesman', regex: /\btradesman\b/i },
  { canonical: 'TRX', regex: /\btrx\b/i },
  { canonical: 'Rubicon', regex: /\brubicon\b/i },
  { canonical: 'Sahara', regex: /\bsahara\b/i },
  { canonical: 'Willys', regex: /\bwillys\b/i },
  { canonical: 'Overland', regex: /\boverland\b/i },
  { canonical: 'Summit', regex: /\bsummit\b/i },
  { canonical: 'Touring', regex: /\btouring\b/i },
  { canonical: 'Elite', regex: /\belite\b/i },
  { canonical: 'Preferred', regex: /\bpreferred\b/i },
  { canonical: 'SR5', regex: /\bsr5\b/i },
  { canonical: 'XSE', regex: /\bxse\b/i },
  { canonical: 'XLE', regex: /\bxle\b/i },
  { canonical: 'EX-L', regex: /\bex-l\b/i },
  { canonical: 'RTL', regex: /\brtl\b/i },
  { canonical: 'PRO-4X', regex: /\bpro[\s-]*4x\b/i },
  { canonical: 'SV', regex: /\bsv\b/i },
  { canonical: 'SL', regex: /\bsl\b/i },
  { canonical: 'LT', regex: /\blt\b/i },
  { canonical: 'WT', regex: /\bwt\b/i },
  { canonical: 'LS', regex: /\bls\b/i },
  { canonical: 'GT', regex: /\bgt\b/i },
  { canonical: 'ST', regex: /\bst\b/i },
];

const SPECIFIC_COLORS = [
  'oxford white',
  'star white',
  'space white',
  'agate black',
  'shadow black',
  'iconic silver',
  'carbonized gray',
  'marsh gray',
  'lead foot',
  'avalanche',
  'antimatter blue',
  'atlas blue',
  'velocity blue',
  'vapor blue',
  'rhapsody blue',
  'rapid red',
  'race red',
  'ruby red',
  'eruption green',
  'shelter green',
  'cactus gray',
  'area 51',
  'azure gray',
  'bronze smoke',
  'dark matter',
];

const BASIC_COLORS = [
  'white',
  'black',
  'silver',
  'gray',
  'grey',
  'blue',
  'red',
  'green',
  'brown',
  'bronze',
  'gold',
  'tan',
  'orange',
  'yellow',
  'burgundy',
  'maroon',
];

const STRICT_PACKAGE_RULES = [
  { label: 'FX4 Off-Road', regex: /\bfx4\b/i, matchRegex: /\bfx4\b/i },
  { label: '301A Package', regex: /\b301a\b/i, matchRegex: /\b301a\b/i },
  { label: '302A Package', regex: /\b302a\b/i, matchRegex: /\b302a\b/i },
  { label: '303A Package', regex: /\b303a\b/i, matchRegex: /\b303a\b/i },
  { label: '501A Package', regex: /\b501a\b/i, matchRegex: /\b501a\b/i },
  { label: '502A Package', regex: /\b502a\b/i, matchRegex: /\b502a\b/i },
  { label: 'Black Appearance Package', regex: /\bblack\s+appearance\b/i, matchRegex: /\bblack\s+appearance\b/i },
  { label: 'Bed Utility Package', regex: /\bbed\s+utility\b/i, matchRegex: /\bbed\s+utility\b/i },
  { label: 'Max Tow / Tow-Haul', regex: /\b(?:max\s+(?:trailer\s+)?tow|tow\s*\/\s*haul)\b/i, matchRegex: /\b(?:max\s+(?:trailer\s+)?tow|tow\s*\/\s*haul)\b/i },
  { label: 'Pro Power Onboard', regex: /\bpro\s+power\b/i, matchRegex: /\bpro\s+power\b/i },
  { label: 'BlueCruise', regex: /\bblue\s*cruise\b/i, matchRegex: /\bblue\s*cruise\b/i },
];

export function splitNaturalLanguageClauses(text) {
  if (!text) return [];
  // Protect decimal numbers (e.g. 6.5, 5.5, 6.75, 3.5, 5.0) before splitting on sentence periods
  const protectedText = String(text).replace(/(\d)\.(\d)/g, '$1__DEC__$2');
  return protectedText
    .split(/[.,;\n•|]+/)
    .map((s) => s.replace(/__DEC__/g, '.').trim())
    .filter(Boolean);
}

function isPreferenceClause(clause) {
  return /\b(?:prefer(?:s|red)?|ideally|nice\s+to\s+have|optional|if\s+possible|bonus)\b/i.test(
    clause
  );
}

/**
 * Normalizes a user-supplied or extracted bed length to canonical values:
 *   "5'" | "5.5'" | "6'" | "6.5'" | "6.75'" | "8'" | ""
 */
export function extractBedLengthFromQuery(rawText) {
  if (!rawText) return '';
  const s = String(rawText).toLowerCase();

  // 6.75 ft / 6 3/4' box (Super Duty short bed)
  if (
    /\b(?:6\.75|6\.8|6[\s-]*3\/4)\s*(?:ft\.?|foot|feet|')?(?:\s*(?:pickup\s*)?(?:bed|box))?\b/i.test(
      s
    ) &&
    (/\b(?:bed|box|ft\.?|foot|feet|')\b/i.test(s) || /3\/4/.test(s))
  ) {
    return "6.75'";
  }

  // 6.5 ft / 6-1/2' box / 78" bed / 157" WB
  if (
    /\b(?:6\.5|6[\s-]*1\/2)\s*(?:ft\.?|foot|feet|')(?:\s*(?:pickup\s*)?(?:bed|box))?/i.test(s) ||
    /\b(?:6\.5|6[\s-]*1\/2)\s*(?:pickup\s*)?(?:bed|box)\b/i.test(s) ||
    /\b(?:bed|box)\s*(?:length\s*(?:of|:)?\s*)?(?:6\.5|6[\s-]*1\/2)\b/i.test(s) ||
    /\b157(?:\.\d+)?\s*(?:in\.?|inch(?:es)?|")?\s*(?:wb|wheelbase)\b/i.test(s) ||
    /\b78(?:\.9)?\s*(?:in\.?|inch(?:es)?|")\s*(?:bed|box)\b/i.test(s)
  ) {
    return "6.5'";
  }

  // 5.5 ft / 5-1/2' box / 5'7" box / 67" bed / 145" WB SuperCrew short bed
  if (
    /\b(?:5\.5|5\.6|5\.7|5[\s-]*1\/2)\s*(?:ft\.?|foot|feet|')(?:\s*(?:pickup\s*)?(?:bed|box))?/i.test(
      s
    ) ||
    /\b5'\s*7"?\s*(?:bed|box)?/i.test(s) ||
    /\b(?:5\.5|5[\s-]*1\/2)\s*(?:pickup\s*)?(?:bed|box)\b/i.test(s) ||
    /\b(?:bed|box)\s*(?:length\s*(?:of|:)?\s*)?(?:5\.5|5[\s-]*1\/2)\b/i.test(s) ||
    /\bshort\s+(?:pickup\s+)?(?:bed|box)\b/i.test(s)
  ) {
    return "5.5'";
  }

  // 8 ft / long bed / 96"-98" bed
  if (
    /\b8(?:\.0)?\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b/i.test(s) ||
    /\b8(?:\.0)?\s*(?:pickup\s*)?(?:bed|box)\b/i.test(s) ||
    /\b(?:bed|box)\s*(?:length\s*(?:of|:)?\s*)?8(?:\.0)?\s*(?:ft\.?|foot|feet|')?\b/i.test(s) ||
    /\blong\s+(?:pickup\s+)?(?:bed|box)\b/i.test(s) ||
    /\b9[678](?:\.\d+)?\s*(?:in\.?|inch(?:es)?|")\s*(?:bed|box)\b/i.test(s)
  ) {
    return "8'";
  }

  // Exact 5 ft bed (midsize e.g. Ranger / Tacoma / Maverick)
  if (
    /\b5(?:\.0)?\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b/i.test(s) ||
    /\b5(?:\.0)?[\s-]*(?:ft|foot)\s*(?:bed|box)\b/i.test(s)
  ) {
    return "5'";
  }

  // Exact 6 ft bed (midsize 6' box)
  if (
    /\b6(?:\.0)?\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b/i.test(s) ||
    /\b6(?:\.0)?[\s-]*(?:ft|foot)\s*(?:bed|box)\b/i.test(s)
  ) {
    return "6'";
  }

  return '';
}

export function bedLengthToCosmosFacetValues(bedLength) {
  const clean = String(bedLength || '')
    .trim()
    .replace(/'$/, '');
  switch (clean) {
    case '5':
      return ['5-ft bed'];
    case '5.5':
      return ["5-1/2' Box", '5.5-Ft.'];
    case '6':
      return ['6-ft bed'];
    case '6.5':
      return ["6-1/2' Box"];
    case '6.75':
      return ["6 3/4' Box"];
    case '8':
      return ["8' Box"];
    default:
      return [];
  }
}

export function formatBedLengthLabel(bedLength) {
  if (!bedLength) return '';
  const clean = bedLength.replace(/'$/, '');
  return `${clean} ft Bed`;
}

/**
 * Extracts verified bed length from a candidate vehicle listing using:
 *  1. DMS BedLength facet stamp (if fetched via Cosmos BedLength refinement)
 *  2. Explicit bed/box length or wheelbase mentions in VehicleName, BodyStyle, Highlights, or FULL VehicleComments
 *  3. Unambiguous cab + overall length geometry (e.g. F-150 Regular Cab 209.1"=6.5', 227.7"=8'; SuperCab 231.7"=6.5', 250.3"=8')
 */
export function extractBedLengthFromVehicle(vc, fullCommentsClean = '', facetBedLength = '') {
  if (facetBedLength) return facetBedLength;

  const title = String(vc?.VehicleName || vc?.title || '');
  const body = `${vc?.VehicleBodyStyle || vc?.bodyStyle || ''} ${vc?.VehicleBodyType || ''}`;
  const highlights = Array.isArray(vc?.VehicleHighlightsModel?.Highlights)
    ? vc.VehicleHighlightsModel.Highlights.join(' | ')
    : Array.isArray(vc?.highlights)
      ? vc.highlights.join(' | ')
      : '';
  const text = `${title} | ${body} | ${highlights} | ${fullCommentsClean}`;

  // 1. Explicit 6.75' / 6 3/4' bed or box
  if (
    /\b(?:6\.75|6[\s-]*3\/4)\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b/i.test(
      text
    ) ||
    /\b6\s+3\/4'\s*box\b/i.test(text)
  ) {
    return "6.75'";
  }

  // 2. Explicit 6.5' / 6-1/2' bed or box (never matching "6.5-inch screen")
  if (
    /\b(?:6\.5|6[\s-]*1\/2)\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:styleside\s+|pickup\s+)?(?:bed|box)\b/i.test(
      text
    ) ||
    /\b6-1\/2'\s*box\b/i.test(text)
  ) {
    return "6.5'";
  }

  // 3. Explicit 5.5' / 5-1/2' bed or box
  if (
    /\b(?:5\.5|5[\s-]*1\/2)\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:styleside\s+|pickup\s+)?(?:bed|box)\b/i.test(
      text
    ) ||
    /\b5'\s*7"?\s*(?:pickup\s*)?(?:bed|box)\b/i.test(text) ||
    /\b5-1\/2'\s*box\b/i.test(text)
  ) {
    return "5.5'";
  }

  // 4. Explicit 8' bed or box (never matching "8-inch screen" or "8-speed")
  if (
    /\b8(?:\.0)?\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:styleside\s+|pickup\s+)?(?:bed|box)\b/i.test(
      text
    ) ||
    /\b8'\s*box\b/i.test(text)
  ) {
    return "8'";
  }

  // 5. Explicit 5-ft or 6-ft midsize bed
  if (/\b5(?:\.0)?\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b/i.test(text)) {
    return "5'";
  }
  if (/\b6(?:\.0)?\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b/i.test(text)) {
    return "6'";
  }

  // 6. Explicit F-150 Wheelbase mentions in dealer build comments
  const modelStr = `${vc?.VehicleModel || vc?.model || ''} ${title}`.toLowerCase();
  const isF150 = /\bf[\s+-]*150\b/.test(modelStr) && !/lightning/.test(modelStr);
  const cab = extractCabStyleFromText(`${body} ${title} ${fullCommentsClean}`);

  if (isF150) {
    if (/\b157(?:\.\d+)?[\s-]*(?:in\.?|inch(?:es)?|")\s*(?:wb|wheelbase)\b/i.test(text)) {
      return "6.5'";
    }
    if (
      cab === 'Crew Cab' &&
      /\b145(?:\.\d+)?[\s-]*(?:in\.?|inch(?:es)?|")\s*(?:wb|wheelbase)\b/i.test(text)
    ) {
      return "5.5'";
    }

    // Unambiguous F-150 Regular Cab & SuperCab overall length geometry
    // (Note: SuperCrew Length=231.7 is intentionally NOT used because ChromeData reports 231.7 on W3L generically)
    const lenNum = Number(vc?.Length ?? vc?.vehicleLength ?? 0);
    if (lenNum > 0) {
      if (cab === 'Regular Cab') {
        if (lenNum >= 207 && lenNum <= 212) return "6.5'";
        if (lenNum >= 225 && lenNum <= 230) return "8'";
      } else if (cab === 'SuperCab') {
        if (lenNum >= 229 && lenNum <= 235) return "6.5'";
        if (lenNum >= 248 && lenNum <= 253) return "8'";
      }
    }
  }

  return '';
}

export function extractCabStyleFromText(rawText) {
  if (!rawText) return '';
  const s = String(rawText);
  if (/\b(?:super\s*crew|crew\s*cab|crewcab| crewmax|megacab|mega\s+cab)\b/i.test(s)) {
    return 'Crew Cab';
  }
  if (
    /\b(?:super\s*cab|extended\s*cab|ext\.?\s*cab|double\s*cab|quad\s*cab|king\s*cab|\bx[12][a-z]\b)\b/i.test(
      s
    )
  ) {
    return 'SuperCab';
  }
  if (/\b(?:regular\s*cab|reg\.?\s*cab|single\s*cab|standard\s*cab)\b/i.test(s)) {
    return 'Regular Cab';
  }
  return '';
}

export function normalizeDoorsInput(rawDoors) {
  if (rawDoors == null) return '';
  const s = String(rawDoors).trim();
  if (!s) return '';
  const lower = s.toLowerCase();
  if (lower === 'any' || lower === 'any doors' || lower === 'all' || lower === '0') {
    return '';
  }
  const digitMatch = lower.match(/\b([2345])\b/);
  if (digitMatch) return digitMatch[1];
  const prefixDigit = lower.match(/^([2345])(?:[-\s]*(?:doors?|dr\.?))?$/);
  if (prefixDigit) return prefixDigit[1];
  if (/\btwo\b/.test(lower)) return '2';
  if (/\bthree\b/.test(lower)) return '3';
  if (/\bfour\b/.test(lower)) return '4';
  if (/\bfive\b/.test(lower)) return '5';
  return '';
}

export function extractDoorsFromQuery(rawText) {
  if (!rawText) return '';
  const scrubbed = String(rawText).replace(
    /\b\d[-\s]*door\s+intelligent\s+access\b|\b(?:garage|barn|roll[\s-]*up|rear|cargo)\s+doors?\b/gi,
    ' '
  );
  const numMatch = scrubbed.match(/\b([2345])[-\s]*(?:doors?|dr\.?)\b/i);
  if (numMatch) return numMatch[1];
  if (/\btwo[-\s]*doors?\b/i.test(scrubbed)) return '2';
  if (/\bthree[-\s]*doors?\b/i.test(scrubbed)) return '3';
  if (/\bfour[-\s]*doors?\b/i.test(scrubbed)) return '4';
  if (/\bfive[-\s]*doors?\b/i.test(scrubbed)) return '5';
  return '';
}

export function formatDoorsLabel(doors) {
  const clean = normalizeDoorsInput(doors);
  if (!clean) return '';
  return `${clean} Doors`;
}

export function extractDoorsFromVehicle(vc, fullCommentsClean = '') {
  if (!vc) return '';

  const explicit = normalizeDoorsInput(vc.doors ?? vc.Doors ?? vc.VehicleDoors);
  if (explicit) return explicit;

  const vin = String(vc.VehicleVin || vc.vin || '').trim().toUpperCase();
  const modelCode = String(vc.VehicleModelCode || vc.modelCode || '').trim().toUpperCase();
  const title = String(vc.VehicleName || vc.title || '').trim();
  const model = String(vc.VehicleModel || vc.model || '').trim();
  const trim = String(vc.VehicleTrim || vc.trim || '').trim();
  const bodyStyle = String(vc.VehicleBodyStyle || vc.bodyStyle || '').trim();
  const bodyType = String(vc.VehicleBodyType || vc.bodyType || '').trim();
  const bodyCombined = `${bodyStyle} ${bodyType} ${title} ${trim}`;

  // 1. Explicit door count in bodyStyle / bodyType / title / trim (e.g. "Sedan 4 Dr.", "4dr Car", "2-Door")
  const explicitBodyMatch = bodyCombined.match(/\b([2345])[-\s]*(?:doors?|dr\.?)\b/i);
  if (explicitBodyMatch) {
    return explicitBodyMatch[1];
  }

  const modelTitleLower = `${model} ${title}`.toLowerCase();
  const lenNum = Number(vc.Length ?? vc.vehicleLength ?? 0) || 0;

  // 2. Full-size Ford Bronco (2-Door vs 4-Door; excludes Bronco Sport which is always 4-Door)
  const isFullSizeBronco =
    /\bbronco\b/.test(modelTitleLower) && !/\bbronco\s+sport\b/.test(modelTitleLower);
  if (isFullSizeBronco) {
    const code = modelCode || (vin.length >= 7 && vin.startsWith('1FM') ? vin.slice(4, 7) : '');
    if (/^E\d[AC]$/.test(code)) return '2';
    if (/^E\d[BDEJ]$/.test(code)) return '4';
    if (lenNum >= 165 && lenNum < 181) return '2';
    if (lenNum >= 184) return '4';
  }

  // 3. Jeep Wrangler (2-Door vs 4-Door Unlimited / 4xe)
  if (/\bwrangler\b/.test(modelTitleLower)) {
    if (/\b(?:unlimited|4xe|rubicon\s+392)\b/i.test(`${title} ${trim} ${fullCommentsClean}`)) {
      return '4';
    }
    if (lenNum >= 183) return '4';
    if (lenNum >= 155 && lenNum < 176) return '2';
  }

  // 4. Scrubbed build-sheet comments check (ignoring Ford "2-door Intelligent Access" keyless entry!)
  if (fullCommentsClean) {
    const scrubbedComments = String(fullCommentsClean).replace(
      /\b\d[-\s]*door\s+intelligent\s+access\b|\b(?:garage|barn|roll[\s-]*up|rear|cargo|sliding)\s+doors?\b/gi,
      ' '
    );
    const commentDoorMatch = scrubbedComments.match(/\b([2345])[-\s]*(?:doors?|dr\.?)\b/i);
    if (commentDoorMatch) {
      return commentDoorMatch[1];
    }
  }

  // 5. Pickup Trucks: Regular Cab = 2 Doors; SuperCab / Extended Cab / Crew Cab / SuperCrew = 4 Doors
  const cab =
    vc.cabStyle || extractCabStyleFromText(`${bodyStyle} ${bodyType} ${title} ${fullCommentsClean}`);
  if (cab === 'Regular Cab' || /^1FT[MN]F1/.test(vin)) {
    return '2';
  }
  if (cab === 'Crew Cab' || cab === 'SuperCab') {
    return '4';
  }
  if (/\b(?:maverick|f[\s-]*150\s+lightning|gladiator|ridgeline|santa\s+cruz)\b/.test(modelTitleLower)) {
    return '4';
  }

  // 6. 2-Door Coupes, Convertibles, and Sports Cars
  if (
    /\b(?:coupe|convertible|roadster|spyder|targa)\b/i.test(bodyCombined) &&
    !/\b(?:gran\s+coupe|4[-\s]*door\s+coupe|sportback)\b/i.test(bodyCombined)
  ) {
    return '2';
  }
  if (
    (/\bmustang\b/.test(modelTitleLower) && !/\bmach[\s-]*e\b/.test(modelTitleLower)) ||
    /\b(?:corvette|camaro|challenger|miata|mx[\s-]*5|brz|gr86|supra|370z|nissan\s+z)\b/.test(
      modelTitleLower
    )
  ) {
    return '2';
  }

  // 7. Hyundai Veloster 3-Door
  if (/\bveloster\b/.test(modelTitleLower)) {
    return '3';
  }

  // 8. Standard 4-Door Sedans, SUVs, Crossovers, Wagons, Hatchbacks, and Minivans
  if (
    /\b(?:sedan|sport\s+utility|suv|utility|wagon|minivan|passenger\s+van|hatchback|crossover)\b/i.test(
      `${bodyStyle} ${bodyType}`
    ) &&
    !isFullSizeBronco &&
    !/\bwrangler\b/.test(modelTitleLower)
  ) {
    return '4';
  }

  if (
    /\b(?:bronco\s+sport|mach[\s-]*e|explorer|escape|edge|expedition|ecosport|fusion|taurus|nautilus|aviator|corsair|navigator|mkz|mkc|mkx|elantra|sonata|tucson|santa\s+fe|palisade|kona|venue|ioniq|cx[\s-]*\d+|mazda\s*3|mazda\s*6|rogue|murano|pathfinder|armada|kicks|altima|sentra|versa|equinox|traverse|tahoe|suburban|trax|trailblazer|blazer|malibu|compass|cherokee|grand\s+cherokee|wagoneer|durango|pacifica|hornet|telluride|sorento|sportage|carnival|k5|ev6|ev9|outback|forester|crosstrek|ascent|wrx|rav4|highlander|4runner|camry|corolla|sienna|prius|cr[\s-]*v|hr[\s-]*v|pilot|passport|odyssey|accord|civic)\b/.test(
      modelTitleLower
    )
  ) {
    return '4';
  }

  return '';
}

export function extractEngineSpecFromText(rawText) {
  if (!rawText) return '';
  const s = String(rawText);

  const dispMatch = s.match(/\b(2\.0|2\.3|2\.5|2\.7|3\.0|3\.3|3\.5|3\.6|5\.0|5\.3|5\.7|6\.2|6\.4|6\.6|6\.7|6\.8|7\.3)\s*l?\b/i);
  if (dispMatch && /\b(?:\d\.\d\s*l|v[68]|ecoboost|powerboost|power\s*stroke|diesel|engine|hemi|godzilla|duramax|cummins)\b/i.test(s)) {
    return `${dispMatch[1]}L`;
  }
  if (/\b(?:power\s*boost|full\s+hybrid|\bhybrid\b)\b/i.test(s)) {
    return 'Hybrid';
  }
  if (/\b(?:diesel|power\s*stroke|duramax|cummins)\b/i.test(s)) {
    return 'Diesel';
  }
  if (/\b(?:plug[\s-]*in\s+hybrid|\bphev\b)\b/i.test(s)) {
    return 'PHEV';
  }
  if (/\b(?:ecoboost)\b/i.test(s)) {
    return 'EcoBoost';
  }
  if (/\bv8\b|\b8[\s-]*cyl(?:inder)?\b/i.test(s)) {
    return 'V8';
  }
  if (/\bv6\b|\b6[\s-]*cyl(?:inder)?\b/i.test(s)) {
    return 'V6';
  }
  return '';
}

export function parseExteriorColors(rawColors) {
  const rawItems = Array.isArray(rawColors)
    ? rawColors.map((c) => String(c || ''))
    : [String(rawColors || '')];

  const seen = new Set();
  const result = [];

  for (const rawItem of rawItems) {
    const parts = rawItem
      .split(/[,;|/]+|\b(?:or|and)\b/gi)
      .map((s) => s.trim())
      .filter(Boolean);

    for (const p of parts) {
      const lower = p.toLowerCase();
      if (lower === 'any' || lower === 'any color' || lower === 'all') continue;
      const canonical =
        lower === 'grey'
          ? 'Gray'
          : p
              .split(/\s+/)
              .map((w) => w.charAt(0).toUpperCase() + w.slice(1).toLowerCase())
              .join(' ');
      const dedupeKey = canonical.toLowerCase();
      if (!seen.has(dedupeKey)) {
        seen.add(dedupeKey);
        result.push(canonical);
      }
    }
  }

  return result;
}

function extractColorFromStrictNotes(strictText) {
  if (!strictText) return '';
  // Remove package/program names containing color words so "Black Appearance Package",
  // "Black Label", "BlueCruise", "Blue Advantage", "Gold Certified" never trigger exterior color filters!
  let cleaned = strictText
    .toLowerCase()
    .replace(
      /\b(?:black\s+appearance|black\s+label|black\s+edition|black\s+widow|black\s+diamond|blue\s*cruise|blue\s+advantage|gold\s+certified|silver\s+certified|red\s+carpet|green\s+vehicle|dark\s+horse|dark\s+slate|medium\s+dark\s+slate|black\s+interior|gray\s+interior|tan\s+interior)\b/gi,
      ' '
    );

  const found = [];
  const seenLower = new Set();

  for (const sc of SPECIFIC_COLORS) {
    if (cleaned.includes(sc)) {
      const formatted = sc
        .split(' ')
        .map((w) => w.charAt(0).toUpperCase() + w.slice(1))
        .join(' ');
      if (!seenLower.has(formatted.toLowerCase())) {
        seenLower.add(formatted.toLowerCase());
        found.push(formatted);
      }
      // Blank out matched specific color phrase so e.g. "oxford white" doesn't also add "White"
      cleaned = cleaned.split(sc).join(' ');
    }
  }

  for (const bc of BASIC_COLORS) {
    if (new RegExp(`\\b${bc}\\b`, 'i').test(cleaned)) {
      const normalized = bc === 'grey' ? 'Gray' : bc.charAt(0).toUpperCase() + bc.slice(1);
      if (!seenLower.has(normalized.toLowerCase())) {
        seenLower.add(normalized.toLowerCase());
        found.push(normalized);
      }
    }
  }

  return found.join(', ');
}

function canonicalizeKnownMake(rawMake) {
  const s = String(rawMake || '').trim();
  if (!s) return '';
  const lower = s.toLowerCase();
  for (const entry of KNOWN_MAKES) {
    if (entry.canonical.toLowerCase() === lower || entry.aliases.includes(lower)) {
      return entry.canonical;
    }
  }
  return '';
}

export function normalizeModelInput(rawMake, rawModel) {
  const cleanMake = String(rawMake || '').trim();
  const cleanModel = String(rawModel || '').trim();
  const exactMake = canonicalizeKnownMake(cleanMake);

  if (!cleanModel) {
    if (exactMake) return { make: exactMake, model: '' };
    if (cleanMake) {
      for (const entry of MODEL_PATTERNS) {
        if (entry.regex.test(cleanMake)) {
          return { make: entry.make, model: entry.model };
        }
      }
    }
    return { make: cleanMake, model: '' };
  }

  for (const entry of MODEL_PATTERNS) {
    if (entry.regex.test(cleanModel)) {
      return {
        make: exactMake || entry.make || cleanMake,
        model: entry.model,
      };
    }
  }
  return {
    make: exactMake || cleanMake,
    model: cleanModel,
  };
}

export const LINCOLN_TRIM_OPTIONS = [
  { value: '', label: 'Any Lincoln Trim' },
  { value: 'Premiere', label: 'Premiere (All)' },
  { value: 'Premiere I', label: 'Premiere I (1)' },
  { value: 'Premiere II', label: 'Premiere II (2)' },
  { value: 'Premiere III', label: 'Premiere III (3)' },
  { value: 'Reserve', label: 'Reserve (All)' },
  { value: 'Reserve I', label: 'Reserve I (1)' },
  { value: 'Reserve II', label: 'Reserve II (2)' },
  { value: 'Reserve III', label: 'Reserve III (3)' },
  { value: 'Black Label', label: 'Black Label' },
];

const LINCOLN_MODEL_REGEX =
  /\b(?:navigator(?:\s+l)?|aviator|nautilus|corsair|continental|mkz|mkx|mkc|mkt|mks|zephyr|town\s+car)\b/i;

function normalizeLincolnLevelToken(rawLevel) {
  if (!rawLevel) return null;
  const s = String(rawLevel).trim().toUpperCase();
  if (s === '1' || s === 'I') return 1;
  if (s === '2' || s === 'II') return 2;
  if (s === '3' || s === 'III') return 3;
  return null;
}

function levelToRoman(level) {
  if (level === 1) return 'I';
  if (level === 2) return 'II';
  if (level === 3) return 'III';
  return '';
}

export function isLincolnContext({ make = '', model = '', title = '', trim = '' } = {}) {
  const mk = String(make || '').trim().toLowerCase();
  if (mk === 'lincoln') return true;
  if (mk && mk !== 'lincoln') return false;
  const combined = `${model || ''} ${title || ''}`.trim();
  if (/\blincoln\b/i.test(combined) || LINCOLN_MODEL_REGEX.test(combined)) {
    return true;
  }
  const tr = String(trim || '').trim();
  if (
    /\b(?:premiere(?:\s+(?:iii|ii|i|[123]))?|premier\s+(?:iii|ii|i|[123])|reserve\s+(?:iii|ii|i|[123])|black\s+label)\b/i.test(
      tr
    )
  ) {
    return true;
  }
  return false;
}

export function parseLincolnTrimDescriptor(
  rawTrim,
  { isLincoln = false, exactOnly = false } = {}
) {
  const cleaned = String(rawTrim || '')
    .replace(/[®™]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  if (!cleaned) return null;

  if (!isLincoln && /\bsummit\s+reserve\b/i.test(cleaned)) {
    return null;
  }

  if (exactOnly) {
    if (/^(?:lincoln\s+)?black\s+label$/i.test(cleaned)) {
      return { family: 'Black Label', level: null, canonical: 'Black Label' };
    }
    const premExact = cleaned.match(
      /^(?:lincoln\s+)?(premiere|premier)(?:[\s-]+(iii|ii|i|3|2|1))?$/i
    );
    if (premExact) {
      const spelledWithE = premExact[1].toLowerCase() === 'premiere';
      const lvl = normalizeLincolnLevelToken(premExact[2]);
      if (lvl != null || spelledWithE || isLincoln) {
        const canonical = lvl != null ? `Premiere ${levelToRoman(lvl)}` : 'Premiere';
        return { family: 'Premiere', level: lvl, canonical };
      }
      return null;
    }
    const resExact = cleaned.match(/^(?:lincoln\s+)?reserve(?:[\s-]+(iii|ii|i|3|2|1))?$/i);
    if (resExact) {
      const lvl = normalizeLincolnLevelToken(resExact[1]);
      const canonical = lvl != null ? `Reserve ${levelToRoman(lvl)}` : 'Reserve';
      return { family: 'Reserve', level: lvl, canonical };
    }
    return null;
  }

  if (/\bblack\s+label\b/i.test(cleaned)) {
    return { family: 'Black Label', level: null, canonical: 'Black Label' };
  }

  const premGranular = cleaned.match(/\bpremiere?[\s-]+(iii|ii|i|[123])\b(?![.\d\w-])/i);
  if (premGranular) {
    const lvl = normalizeLincolnLevelToken(premGranular[1]);
    if (lvl != null) {
      return {
        family: 'Premiere',
        level: lvl,
        canonical: `Premiere ${levelToRoman(lvl)}`,
      };
    }
  }

  const resGranular = cleaned.match(/\breserve[\s-]+(iii|ii|i|[123])\b(?![.\d\w-])/i);
  if (resGranular) {
    const lvl = normalizeLincolnLevelToken(resGranular[1]);
    if (lvl != null) {
      return {
        family: 'Reserve',
        level: lvl,
        canonical: `Reserve ${levelToRoman(lvl)}`,
      };
    }
  }

  if (/\bpremiere\b/i.test(cleaned) || (isLincoln && /\bpremier\b/i.test(cleaned))) {
    return { family: 'Premiere', level: null, canonical: 'Premiere' };
  }

  if (/\breserve\b/i.test(cleaned)) {
    return { family: 'Reserve', level: null, canonical: 'Reserve' };
  }

  return null;
}

export function mapLincolnEquipmentGroupToGranularTrim(
  rawCode,
  { model = '', year = null } = {}
) {
  const code = String(rawCode || '')
    .trim()
    .toUpperCase();
  if (!code) return '';
  if (code === '800A' || code === '801A') return 'Black Label';

  const mLower = String(model || '').toLowerCase();
  const yr = year != null && Number(year) > 0 ? Number(year) : null;

  if (mLower.includes('nautilus')) {
    if (yr == null || yr >= 2024) {
      if (code === '100A' || code === '101A') return 'Premiere I';
      if (code === '102A') return 'Premiere II';
      if (code === '103A') return 'Premiere III';
      if (code === '200A' || code === '201A') return 'Reserve I';
      if (code === '202A') return 'Reserve II';
      if (code === '203A') return 'Reserve III';
    } else {
      if (code === '100A') return 'Premiere I';
      if (code === '101A') return 'Premiere II';
      if (code === '102A') return 'Premiere III';
      if (code === '200A') return 'Reserve I';
      if (code === '201A') return 'Reserve II';
      if (code === '202A') return 'Reserve III';
    }
  } else if (mLower.includes('aviator')) {
    if (code === '100A') return 'Premiere I';
    if (code === '101A') return 'Premiere II';
    if (code === '102A') return 'Premiere III';
    if (yr != null && yr <= 2021) {
      if (code === '200A' || code === '201A' || code === '208A') return 'Reserve I';
      if (code === '202A') return 'Reserve II';
    } else {
      if (code === '200A') return 'Reserve I';
      if (code === '201A') return 'Reserve II';
      if (code === '202A' || code === '203A') return 'Reserve III';
    }
  } else if (mLower.includes('corsair')) {
    if (code === '100A') return 'Premiere I';
    if (code === '101A') return 'Premiere II';
    if (code === '102A') return 'Premiere III';
    if (code === '200A') return 'Reserve I';
    if (code === '201A') return 'Reserve II';
    if (code === '202A' || code === '203A') return 'Reserve III';
  } else if (mLower.includes('navigator')) {
    if (code === '100A') return 'Premiere I';
    if (yr != null && yr <= 2024) {
      if (code === '200A') return 'Reserve I';
      if (code === '201A') return 'Reserve II';
      if (code === '202A') return 'Reserve III';
    } else {
      if (code === '200A' || code === '201A') return 'Reserve I';
      if (code === '202A') return 'Reserve II';
      if (code === '203A') return 'Reserve III';
    }
  } else {
    if (code === '100A') return 'Premiere I';
    if (code === '101A') return 'Premiere II';
    if (code === '102A' || code === '103A') return 'Premiere III';
    if (code === '200A') return 'Reserve I';
    if (code === '201A' || code === '202A') return 'Reserve II';
    if (code === '203A') return 'Reserve III';
  }

  return '';
}

export function extractLincolnVdpPackageLabelsFromHtml(rawHtml) {
  if (!rawHtml) return [];
  const body = String(rawHtml)
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ');

  const candidates = [];
  const optMatch = body.match(/id=["']Options["'][^>]*>([\s\S]{0,6000})/i);
  const scopes = optMatch ? [optMatch[1], body] : [body];

  for (const scope of scopes) {
    const tagMatches = scope.matchAll(
      /<(?:strong|h4)[^>]*>([\s\S]*?)<\/(?:strong|h4)>|class=["'][^"']*(?:vc_build_package_name|package-info__name)[^"']*["'][^>]*>([\s\S]*?)<\//gi
    );
    for (const m of tagMatches) {
      const text = String(m[1] || m[2] || '')
        .replace(/<[^>]+>/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
      if (
        text &&
        text.length <= 100 &&
        /(?:premiere?|reserve)\s*(?:i{1,3}|[123])\b|equipment\s+group\s*\d{3}a|\b[128]0[01238]a\b|black\s+label/i.test(
          text
        )
      ) {
        candidates.push(text);
      }
    }
    if (candidates.length > 0 && optMatch && scope === optMatch[1]) {
      break;
    }
  }

  return [...new Set(candidates)];
}

export function extractLincolnGranularTrim(
  vehicle = {},
  { vdpLabels = [], fullCommentsClean = '' } = {}
) {
  const make = String(vehicle?.make || vehicle?.VehicleMake || '').trim();
  const model = String(vehicle?.model || vehicle?.VehicleModel || '').trim();
  const title = String(vehicle?.title || vehicle?.VehicleName || '').trim();
  const rawTrim = String(
    vehicle?.trim || vehicle?.VehicleTrim || vehicle?.VehicleRuleAdjustedTrim || ''
  ).trim();
  const yearRaw = Number(vehicle?.year || vehicle?.VehicleYear || 0) || null;
  const inferredYear =
    yearRaw ||
    (title.match(/\b(20[12]\d)\b/) ? Number(title.match(/\b(20[12]\d)\b/)[1]) : null);

  if (!isLincolnContext({ make, model, title, trim: rawTrim })) {
    return '';
  }

  const effectiveModel =
    model ||
    (LINCOLN_MODEL_REGEX.test(title) ? (title.match(LINCOLN_MODEL_REGEX)?.[0] || '') : '');

  // 1. Structured trim, title, and VDP package header labels
  const structuredSources = [
    rawTrim,
    title,
    ...(Array.isArray(vdpLabels) ? vdpLabels.map((s) => String(s || '')) : []),
  ];
  for (const src of structuredSources) {
    const desc = parseLincolnTrimDescriptor(src, { isLincoln: true });
    if (desc && (desc.level != null || desc.family === 'Black Label')) {
      return desc.canonical;
    }
  }

  // 2. Highlights & full dealer comments / option text
  const highlightsList = Array.isArray(vehicle?.highlights)
    ? vehicle.highlights
    : Array.isArray(vehicle?.allHighlights)
      ? vehicle.allHighlights
      : Array.isArray(vehicle?.matchedFeatures)
        ? vehicle.matchedFeatures
        : Array.isArray(vehicle?.VehicleHighlightsModel?.Highlights)
          ? vehicle.VehicleHighlightsModel.Highlights
          : [];
  const comments = [
    ...(Array.isArray(vdpLabels) ? vdpLabels : []),
    ...highlightsList,
    fullCommentsClean,
    vehicle?.fullCommentsSearchText || '',
    vehicle?.commentsSummary || '',
    vehicle?.agentSummary || '',
  ]
    .filter(Boolean)
    .join(' | ');

  if (comments) {
    if (/\bblack\s+label\b/i.test(comments) || /\bequipment\s+group\s*80[01]a\b/i.test(comments)) {
      return 'Black Label';
    }

    // Case-sensitive uppercase Roman numerals (I, II, III) in free-form comments avoid matching pronoun "I"
    const romanMatch = comments.match(/\b([Pp]remiere?|[Rr]eserve)\s+(III|II|I)\b(?![-\w])/);
    if (romanMatch) {
      const fam = /^p/i.test(romanMatch[1]) ? 'Premiere' : 'Reserve';
      const lvl = normalizeLincolnLevelToken(romanMatch[2]);
      if (lvl != null) return `${fam} ${levelToRoman(lvl)}`;
    }

    // Arabic 1/2/3 in build package / trim context
    const arabicMatch = comments.match(
      /\b(Premiere?|Reserve)\s+([123])\b(?=\s*(?:Equipment\s+Group|Package|Pkg|Trim|Series|AWD|FWD|RWD|4WD|:|\(|\||,|$))/i
    );
    if (arabicMatch) {
      const fam = /^p/i.test(arabicMatch[1]) ? 'Premiere' : 'Reserve';
      const lvl = normalizeLincolnLevelToken(arabicMatch[2]);
      if (lvl != null) return `${fam} ${levelToRoman(lvl)}`;
    }

    // Model-aware OEM Lincoln Equipment Group fallback (100A-103A, 200A-203A, 208A, 800A-801A)
    const eqMatch = comments.match(
      /\b(?:Equipment\s+Group\s*([128]0[01238]A)|([128]0[01238]A)\s+(?:Equipment\s+Group|Package|Premiere?|Reserve|Standard|High))\b/i
    );
    if (eqMatch) {
      const eqCode = eqMatch[1] || eqMatch[2];
      const mapped = mapLincolnEquipmentGroupToGranularTrim(eqCode, {
        model: effectiveModel,
        year: inferredYear,
      });
      if (mapped) return mapped;
    }
  }

  // 3. Base Lincoln trim fallback (Premiere / Reserve / Black Label)
  for (const src of [rawTrim, title]) {
    const baseDesc = parseLincolnTrimDescriptor(src, { isLincoln: true });
    if (baseDesc) return baseDesc.canonical;
  }

  return rawTrim;
}

export function upgradeLincolnTitleWithGranularTrim(rawTitle, granularTrim) {
  const title = String(rawTitle || '').trim();
  const gran = String(granularTrim || '').trim();
  if (!title || !gran) return title;

  const desc = parseLincolnTrimDescriptor(gran, { isLincoln: true });
  if (!desc) return title;

  if (desc.family === 'Black Label') {
    if (/\bblack\s+label\b/i.test(title)) return title;
    return `${title} Black Label`.replace(/\s+/g, ' ').trim();
  }

  if (desc.level != null) {
    const existingDesc = parseLincolnTrimDescriptor(title, { isLincoln: true });
    if (existingDesc && existingDesc.family === desc.family && existingDesc.level === desc.level) {
      // Standardize e.g. "Premier 2" in title to "Premiere II"
      return title
        .replace(/\b(?:premiere?|reserve)[\s-]+(?:iii|ii|i|[123])\b/i, desc.canonical)
        .replace(/\s+/g, ' ')
        .trim();
    }
    const baseFamRegex =
      desc.family === 'Premiere'
        ? /\bpremiere?\b(?![\s-]+(?:iii|ii|i|[123])\b)/i
        : /\breserve\b(?![\s-]+(?:iii|ii|i|[123])\b)/i;
    if (baseFamRegex.test(title)) {
      return title.replace(baseFamRegex, desc.canonical).replace(/\s+/g, ' ').trim();
    }
    if (/\blincoln\b/i.test(title)) {
      return `${title} ${desc.canonical}`.replace(/\s+/g, ' ').trim();
    }
  }

  return title;
}

export function upgradeLincolnVehicleTrimAndTitle(
  vehicle,
  { vdpLabels = [], fullCommentsClean = '' } = {}
) {
  if (!vehicle || typeof vehicle !== 'object') return vehicle;
  if (
    !isLincolnContext({
      make: vehicle.make,
      model: vehicle.model,
      title: vehicle.title,
      trim: vehicle.trim,
    })
  ) {
    return vehicle;
  }

  const granular = extractLincolnGranularTrim(vehicle, { vdpLabels, fullCommentsClean });
  if (!granular) return vehicle;

  const currentDesc = parseLincolnTrimDescriptor(vehicle.trim, { isLincoln: true });
  const nextDesc = parseLincolnTrimDescriptor(granular, { isLincoln: true });
  const finalTrim =
    currentDesc?.level != null && nextDesc?.level == null ? currentDesc.canonical : granular;

  const upgradedTitle = upgradeLincolnTitleWithGranularTrim(vehicle.title, finalTrim);
  const highlights = Array.isArray(vehicle.highlights) ? [...vehicle.highlights] : [];
  if (
    nextDesc &&
    (nextDesc.level != null || nextDesc.family === 'Black Label') &&
    !highlights.some((h) => String(h).toLowerCase() === finalTrim.toLowerCase())
  ) {
    highlights.unshift(finalTrim);
  }

  return {
    ...vehicle,
    trim: finalTrim,
    title: upgradedTitle,
    highlights,
  };
}

function extractTrimFromText(text, currentModel = '', currentMake = '') {
  if (!text) return '';
  // Strip the matched model phrase first so e.g. "Bronco Sport" does NOT extract "Sport" as trim!
  let working = String(text);
  if (currentModel) {
    const escapedModel = currentModel
      .replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      .replace(/[\s-]+/g, '[\\s+-]*');
    working = working.replace(new RegExp(`\\b${escapedModel}\\b`, 'gi'), ' ');
  }
  const lincolnCtx = isLincolnContext({
    make: currentMake,
    model: currentModel,
    title: text,
  });
  for (const tp of TRIM_PATTERNS) {
    if (tp.regex.test(working)) {
      if (tp.canonical === 'Premier' && lincolnCtx) {
        return 'Premiere';
      }
      return tp.canonical;
    }
  }
  const fordActiveCtx =
    String(currentMake || '').trim().toLowerCase() === 'ford' ||
    /\b(?:ford|explorer|escape|expedition)\b/i.test(`${currentModel} ${text}`);
  if (
    fordActiveCtx &&
    /\bactive\b(?!\s+(?:comfort|safety|recall|cruise|lane|park|grille|shutter|noise|suspension|exhaust|damping))/i.test(
      working
    )
  ) {
    return 'Active';
  }
  return '';
}

function extractYearRangeFromText(text) {
  if (!text) return { minYear: null, maxYear: null };
  const s = String(text);

  const rangeMatch = s.match(/\b(20[12]\d)\s*(?:-|–|—|to|through|thru)\s*(20[12]\d)\b/i);
  if (rangeMatch) {
    const y1 = Number(rangeMatch[1]);
    const y2 = Number(rangeMatch[2]);
    return { minYear: Math.min(y1, y2), maxYear: Math.max(y1, y2) };
  }

  const minPlusMatch = s.match(/\b(20[12]\d)\s*(?:\+|or\s+newer|and\s+newer|and\s+up|up)\b/i);
  if (minPlusMatch) {
    return { minYear: Number(minPlusMatch[1]), maxYear: null };
  }

  const singleYear = s.match(/\b(20[12]\d)\b/);
  if (singleYear) {
    const yr = Number(singleYear[1]);
    return { minYear: yr, maxYear: yr };
  }

  return { minYear: null, maxYear: null };
}

function extractMaxMileageFromText(text) {
  if (!text) return null;
  const m = String(text).match(
    /(?:under|below|less\s+than|max|up\s+to|<=?)\s*(\d{1,3}(?:,\d{3})+|\d+(?:\.\d+)?)\s*(k)?\s*(?:miles?|mi\.?)\b|\b(\d{1,3}(?:,\d{3})+|\d+)\s*(k)\s*(?:miles?|mi\.?)\b/i
  );
  if (!m) return null;
  if (m[1]) {
    let v = parseFloat(m[1].replace(/,/g, ''));
    if (m[2] || v < 500) v *= 1000;
    return v > 0 ? Math.round(v) : null;
  }
  if (m[3]) {
    const v = parseFloat(m[3].replace(/,/g, '')) * 1000;
    return v > 0 ? Math.round(v) : null;
  }
  return null;
}

/**
 * Full natural-language + structured criteria normalization.
 */
export function parseNaturalLanguageCriteria(guest = {}) {
  const featuresList = Array.isArray(guest.features)
    ? guest.features.map((f) => String(f).trim()).filter(Boolean)
    : [];
  const rawNotes = String(guest.notes || '').trim();
  const combinedRaw = `${rawNotes} ${featuresList.join(' ')}`.trim();

  const clauses = splitNaturalLanguageClauses(rawNotes);
  const strictClauses = clauses.filter((c) => !isPreferenceClause(c));
  const preferenceClauses = clauses.filter((c) => isPreferenceClause(c));
  const strictNotes = strictClauses.join(' ; ');
  const strictCombined = `${strictNotes} ${featuresList.join(' ')}`.trim();
  const lowerAll = combinedRaw.toLowerCase();
  const lowerStrict = strictCombined.toLowerCase();

  // 1. Normalize Make & Model (from explicit fields first, then natural language)
  let { make, model } = normalizeModelInput(guest.make, guest.model);

  if (!make && lowerAll) {
    for (const entry of KNOWN_MAKES) {
      const hit = entry.aliases.some((alias) =>
        new RegExp(`\\b${alias.replace('-', '[-\\s]?')}\\b`, 'i').test(lowerAll)
      );
      if (hit) {
        make = entry.canonical;
        break;
      }
    }
  }

  if (!model && combinedRaw) {
    const searchOrder = [strictCombined, combinedRaw].filter(Boolean);
    for (const candidateText of searchOrder) {
      for (const entry of MODEL_PATTERNS) {
        if (make && entry.make.toLowerCase() !== make.toLowerCase()) continue;
        if (entry.regex.test(candidateText)) {
          model = entry.model;
          if (!make) make = entry.make;
          break;
        }
      }
      if (model) break;
    }
    // Second pass without make restriction if user left make empty
    if (!model) {
      for (const entry of MODEL_PATTERNS) {
        if (entry.regex.test(combinedRaw)) {
          model = entry.model;
          if (!make) make = entry.make;
          break;
        }
      }
    }
  }

  // 2. Normalize Trim (from explicit field, inline make/model text, or strict natural language clauses)
  const lincolnQueryCtx = isLincolnContext({
    make,
    model,
    title: combinedRaw,
    trim: guest.trim,
  });
  let trim = String(guest.trim || '').trim();
  if (trim) {
    const lincolnExact = parseLincolnTrimDescriptor(trim, {
      isLincoln: lincolnQueryCtx,
      exactOnly: true,
    });
    if (lincolnExact) {
      trim = lincolnExact.canonical;
    } else {
      const canonicalTrim = extractTrimFromText(trim, model, make);
      if (canonicalTrim && canonicalTrim.toLowerCase() === trim.toLowerCase()) {
        trim = canonicalTrim;
      }
    }
  } else {
    const inlineMakeModel = `${guest.make || ''} ${guest.model || ''}`.trim();
    if (inlineMakeModel) {
      trim = extractTrimFromText(inlineMakeModel, model, make);
    }
    if (!trim && strictCombined) {
      trim = extractTrimFromText(strictCombined, model, make);
    }
  }

  // 3. Bed Length, Cab Style & Number of Doors
  const explicitBed = String(guest.bedLength || '').trim();
  const bedLength =
    explicitBed ||
    extractBedLengthFromQuery(strictCombined) ||
    extractBedLengthFromQuery(combinedRaw);

  const explicitCab = String(guest.cabStyle || '').trim();
  const cabStyle = explicitCab || extractCabStyleFromText(strictCombined);

  const explicitDoors = normalizeDoorsInput(guest.doors);
  const doors =
    explicitDoors ||
    extractDoorsFromQuery(strictCombined) ||
    extractDoorsFromQuery(combinedRaw);

  // 4. Engine / Powertrain (strict only from non-preference clauses!)
  const explicitEngine = String(guest.engineSpec || '').trim();
  const engineSpec = explicitEngine || extractEngineSpecFromText(strictNotes);

  // 5. Min & Max Price
  let minPrice =
    guest.minPrice != null && Number(guest.minPrice) > 0 ? Number(guest.minPrice) : null;
  if (minPrice != null && minPrice > 0 && minPrice < 500) {
    minPrice = minPrice * 1000;
  }

  let maxPrice =
    guest.maxPrice != null && Number(guest.maxPrice) > 0 ? Number(guest.maxPrice) : null;
  if (maxPrice != null && maxPrice > 0 && maxPrice < 500) {
    maxPrice = maxPrice * 1000;
  }

  if ((minPrice == null || maxPrice == null) && combinedRaw) {
    const bounds = extractPriceBoundsFromText(combinedRaw);
    if (minPrice == null && bounds.minPrice != null) {
      minPrice = bounds.minPrice;
    }
    if (maxPrice == null && bounds.maxPrice != null) {
      maxPrice = bounds.maxPrice;
    }
  }
  if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
    [minPrice, maxPrice] = [maxPrice, minPrice];
  }

  // 6. Min/Max Year & Max Mileage
  let minYear = guest.minYear != null && Number(guest.minYear) > 0 ? Number(guest.minYear) : null;
  let maxYear = guest.maxYear != null && Number(guest.maxYear) > 0 ? Number(guest.maxYear) : null;
  if (minYear == null && maxYear == null && strictNotes) {
    const yr = extractYearRangeFromText(strictNotes);
    minYear = yr.minYear;
    maxYear = yr.maxYear;
  }

  let maxMileage =
    guest.maxMileage != null && Number(guest.maxMileage) > 0 ? Number(guest.maxMileage) : null;
  if (maxMileage == null && combinedRaw) {
    maxMileage = extractMaxMileageFromText(combinedRaw);
  }

  // 7. Condition
  let condition = String(guest.condition || 'Any').trim() || 'Any';
  if (condition === 'Any' && lowerStrict) {
    const hasNewAndUsed =
      /\bnew\s+(?:or|and)\s+(?:used|pre-?owned)\b|\b(?:pre-?owned|used)\s+or\s+cpo\b/i.test(
        lowerStrict
      );
    if (!hasNewAndUsed) {
      if (/\bcpo\b|\bcertified\s+pre-?owned\b/i.test(lowerStrict)) {
        condition = 'CPO';
      } else if (/\b(?:pre-?owned|used)\b/i.test(lowerStrict)) {
        condition = 'Pre-Owned';
      } else if (/\bnew\b/i.test(lowerStrict) && !/\blike\s+new\b/i.test(lowerStrict)) {
        condition = 'New';
      }
    }
  }

  // 8. Drivetrain
  let drivetrain = String(guest.drivetrain || 'Any').trim() || 'Any';
  if (drivetrain === 'Any' && lowerStrict) {
    if (/\b(?:4wd|4x4|four[\s-]wheel[\s-]drive|4[\s-]wheel[\s-]drive)\b/i.test(lowerStrict)) {
      drivetrain = '4WD';
    } else if (/\b(?:awd|all[\s-]wheel[\s-]drive)\b/i.test(lowerStrict)) {
      drivetrain = 'AWD';
    } else if (/\b(?:rwd|2wd|4x2|rear[\s-]wheel[\s-]drive)\b/i.test(lowerStrict)) {
      drivetrain = 'RWD';
    } else if (/\b(?:fwd|front[\s-]wheel[\s-]drive)\b/i.test(lowerStrict)) {
      drivetrain = 'FWD';
    }
  }

  let transmission = normalizeTransmissionSpec(guest.transmission);
  if (transmission === 'Any' && strictCombined) {
    const extractedTrans = extractTransmissionFromText(strictCombined);
    if (extractedTrans) {
      transmission = extractedTrans;
    }
  }

  let vehicleType = normalizeVehicleTypeSpec(guest.vehicleType);
  if (vehicleType === 'Any' && strictNotes) {
    const extractedType = extractVehicleTypeFromText(strictNotes, {
      resolvedMake: make,
      resolvedModel: model,
    });
    if (extractedType) {
      vehicleType = extractedType;
    }
  }

  // 9. Exterior Color(s) — supports single or multiple chosen colors
  const explicitColors = parseExteriorColors(
    Array.isArray(guest.exteriorColors) && guest.exteriorColors.length > 0
      ? guest.exteriorColors
      : guest.exteriorColor
  );
  const parsedNoteColors =
    explicitColors.length === 0 && strictNotes
      ? parseExteriorColors(extractColorFromStrictNotes(strictNotes))
      : [];
  const exteriorColors = explicitColors.length > 0 ? explicitColors : parsedNoteColors;
  const exteriorColor = exteriorColors.join(', ');

  // 10. Dealership Location Hints
  const locationHints = LOCATION_KEYWORDS.filter((loc) => lowerAll.includes(loc));

  // 11. Explicit Strict Packages (only from non-preference clauses)
  const strictPackages = STRICT_PACKAGE_RULES.filter((rule) => rule.regex.test(strictCombined)).map(
    (r) => r.label
  );

  return {
    ...guest,
    vehicleType,
    make,
    model,
    trim,
    bedLength,
    cabStyle,
    doors,
    engineSpec,
    condition,
    drivetrain,
    transmission,
    minYear,
    maxYear,
    minPrice,
    maxPrice,
    maxMileage,
    exteriorColor,
    exteriorColors,
    features: featuresList,
    notes: rawNotes,
    locationHints,
    strictPackages,
    preferenceClauses,
  };
}

function parsePriceCandidateValue(rawNumStr, kSuffix, hasDollarSign) {
  if (!rawNumStr) return null;
  const cleanStr = String(rawNumStr).trim();
  const hasComma = cleanStr.includes(',');
  let val = parseFloat(cleanStr.replace(/,/g, ''));
  if (!Number.isFinite(val) || val <= 0) return null;
  const hasK = Boolean(kSuffix);
  if (hasK) {
    val *= 1000;
  } else if (hasDollarSign && val < 500) {
    val *= 1000;
  }
  if (val < 1000) return null;
  if (!hasDollarSign && !hasK && !hasComma && val >= 1900 && val <= 2100) {
    return null;
  }
  return val;
}

export function extractPriceBoundsFromText(text = '') {
  const s = String(text || '');
  if (!s.trim()) return { minPrice: null, maxPrice: null };

  let extractedMin = null;
  let extractedMax = null;

  // 1. Price range: "between $25k and $40k", "$25,000 - $40,000", "from $30k to $45k", "25k-40k"
  const rangeRegex =
    /(?:between\s+|from\s+)?(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\s*(?:to|and|through|thru|[-–—])\s*(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\b(?![\d]|,\d|\.\d|\s*(?:k\b|thousand\b|mi\b|miles?\b|km\b|doors?\b|dr\b|ft\b|feet\b|foot\b|speed\b))/gi;
  for (const rm of s.matchAll(rangeRegex)) {
    const d1 = Boolean(rm[1]);
    const k1 = rm[3] || '';
    const d2 = Boolean(rm[4]);
    const k2 = rm[6] || '';
    const hasPriceSignal =
      d1 ||
      d2 ||
      Boolean(k1) ||
      Boolean(k2) ||
      rm[2].includes(',') ||
      rm[5].includes(',') ||
      /^(?:between|from)/i.test(rm[0].trim());
    if (!hasPriceSignal) continue;
    const effectiveK1 =
      k1 || (!k1 && k2 && parseFloat(rm[2].replace(/,/g, '')) < 500 ? 'k' : '');
    const v1 = parsePriceCandidateValue(rm[2], effectiveK1, d1 || d2);
    const v2 = parsePriceCandidateValue(rm[5], k2, d2 || d1);
    if (v1 != null && v2 != null && v1 >= 1000 && v2 >= 1000) {
      extractedMin = Math.min(v1, v2);
      extractedMax = Math.max(v1, v2);
      break;
    }
  }

  // 2. Explicit minimum price: "over $30k", "above $25,000", "at least 20k", "min price $35,000", "$30k+"
  if (extractedMin == null) {
    const minRegex =
      /(?:\b(?:over|above|minimum(?:\s+price)?(?:\s+of)?|min(?:\s+price)?(?:\s+of)?|at\s+least|more\s+than|starting\s+(?:at|from)|priced?\s+from)|>=?)\s*(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\b(?![\d]|,\d|\.\d|\s*(?:k\b|thousand\b|mi\b|miles?\b|km\b))|(\$\s*)(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\s*\+/i;
    const minM = s.match(minRegex);
    if (minM) {
      if (minM[2]) {
        const hasDollar = Boolean(minM[1]);
        const numVal = parseFloat(minM[2].replace(/,/g, ''));
        const impliedK = !minM[3] && numVal > 0 && numVal < 500 ? 'k' : minM[3];
        const v = parsePriceCandidateValue(minM[2], impliedK, hasDollar);
        if (v != null) extractedMin = v;
      } else if (minM[5]) {
        const v = parsePriceCandidateValue(minM[5], minM[6], Boolean(minM[4]));
        if (v != null) extractedMin = v;
      }
    }
  }

  // 3. Explicit maximum price: "under $60k", "below $45,000", "max $50k", "up to $35,000", "budget $40k"
  if (extractedMax == null) {
    const maxRegex =
      /(?:\b(?:under|below|max(?:\s+price)?(?:\s+of)?|maximum(?:\s+price)?(?:\s+of)?|up\s+to|less\s+than|no\s+more\s+than|around|budget(?:\s+of)?)|<=?)\s*(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\b(?![\d]|,\d|\.\d|\s*(?:k\b|thousand\b|mi\b|miles?\b|km\b))/i;
    const maxM = s.match(maxRegex);
    if (maxM && maxM[2]) {
      const hasDollar = Boolean(maxM[1]);
      const numVal = parseFloat(maxM[2].replace(/,/g, ''));
      const impliedK = !maxM[3] && numVal > 0 && numVal < 500 ? 'k' : maxM[3];
      const v = parsePriceCandidateValue(maxM[2], impliedK, hasDollar);
      if (v != null) extractedMax = v;
    }
  }

  // 4. Fallback standalone "$45k" or "$45,000" -> maxPrice only when no minPrice/range consumed it
  if (extractedMin == null && extractedMax == null) {
    const standaloneDollarRegex =
      /\$\s*(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)\b(?!\s*\+)|\$\s*(\d{1,3}(?:,\d{3})+)\b(?!\s*\+)/i;
    const sm = s.match(standaloneDollarRegex);
    if (sm) {
      if (sm[1]) {
        const v = parsePriceCandidateValue(sm[1], sm[2], true);
        if (v != null) extractedMax = v;
      } else if (sm[3]) {
        const v = parsePriceCandidateValue(sm[3], '', true);
        if (v != null) extractedMax = v;
      }
    }
  }

  return { minPrice: extractedMin, maxPrice: extractedMax };
}


export function expandPrestonModelVariants(make, model) {
  const m = String(model || '').trim();
  if (!m) return [];
  const variants = new Set([m]);

  const sdMatch = m.match(/^f[\s-]*([2345]50)$/i);
  if (sdMatch) {
    const num = sdMatch[1];
    variants.add(`F-${num}`);
    variants.add(`Super Duty F-${num}`);
    variants.add(`Super Duty F-${num} SRW`);
    variants.add(`Super Duty F-${num} DRW`);
    variants.add(`F-${num} Super Duty`);
  } else if (/^f[\s-]*150$/i.test(m)) {
    variants.add('F-150');
  } else if (/^(?:mustang\s+)?mach[\s-]*e$/i.test(m)) {
    variants.add('Mustang Mach-E');
  } else if (/^cx[\s-]*(\d+)$/i.test(m)) {
    const num = m.match(/\d+/)[0];
    variants.add(`CX-${num}`);
    variants.add(`Mazda CX-${num}`);
  } else if (/^mazda\s*3$/i.test(m)) {
    variants.add('Mazda3');
    variants.add('Mazda3 Sedan');
    variants.add('Mazda3 Hatchback');
  } else if (/^(?:mx[\s-]*5(?:\s+miata)?|miata)$/i.test(m)) {
    variants.add('Mazda MX-5 Miata');
    variants.add('Mazda MX-5 Miata RF');
  } else if (String(make || '').toLowerCase() === 'ram' && /^(1500|2500|3500)$/.test(m)) {
    variants.add(m);
    variants.add(`Ram ${m}`);
  } else if (/^silverado\s*2500/i.test(m)) {
    variants.add('Silverado 2500 HD');
    variants.add('Silverado 2500HD');
  }

  return Array.from(variants);
}

function compactAlnum(s) {
  return String(s || '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '');
}

export function doesVehicleMatchModel(targetModel, vehicle) {
  const cleanTarget = String(targetModel || '').trim();
  if (!cleanTarget) return true;

  const vModel = String(vehicle?.model || '').trim();
  const vTitle = String(vehicle?.title || '').trim();
  const combinedLower = `${vModel} ${vTitle}`.toLowerCase();

  // Prevent well-known prefix collisions between distinct vehicle lines!
  const targetLower = cleanTarget.toLowerCase();
  if (targetLower === 'bronco' && /\bbronco\s+sport\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'mustang' && /\bmach[\s-]*e\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'cherokee' && /\bgrand\s+cherokee\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'grand cherokee' && /\bgrand\s+cherokee\s+l\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'wagoneer' && /\bgrand\s+wagoneer\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'corolla' && /\bcorolla\s+cross\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'highlander' && /\bgrand\s+highlander\b/i.test(combinedLower)) {
    return false;
  }
  if (targetLower === 'navigator' && /\bnavigator\s+l\b/i.test(combinedLower)) {
    return false;
  }
  if (
    /^f[\s-]*150$/i.test(cleanTarget) &&
    /\blightning\b/i.test(combinedLower)
  ) {
    return false;
  }

  // F-Series check (e.g. F-150 vs F-250 vs F-350)
  const fMatch = cleanTarget.match(/^f[\s-]*(\d{3})$/i);
  if (fMatch) {
    const num = fMatch[1];
    return new RegExp(`\\bf[\\s+-]*${num}\\b`, 'i').test(combinedLower);
  }

  // CX-5 vs CX-50 / CX-30 / CX-90 exact token check
  const cxMatch = cleanTarget.match(/^cx[\s-]*(\d+)$/i);
  if (cxMatch) {
    const num = cxMatch[1];
    return new RegExp(`\\bcx[\\s-]*${num}\\b`, 'i').test(combinedLower);
  }

  // General word-boundary token check + compact fallback (for CRV -> CR-V, RAV-4 -> RAV4)
  const normTokens = cleanTarget
    .toLowerCase()
    .replace(/[-+]/g, ' ')
    .split(/\s+/)
    .filter(Boolean);
  const hayWords = combinedLower.replace(/[-+®™]/g, ' ');
  const allWordBoundary = normTokens.every((tok) =>
    new RegExp(`\\b${tok.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}\\b`, 'i').test(hayWords)
  );
  if (allWordBoundary) return true;

  const targetCompact = compactAlnum(cleanTarget);
  const vModelCompact = compactAlnum(vModel);
  if (targetCompact.length >= 3 && vModelCompact === targetCompact) {
    return true;
  }

  return false;
}

/**
 * Strict word-boundary + Lincoln granular trim check:
 *   - Lincoln trims: supports Premiere / Premier (all or I / II / III / 1 / 2 / 3),
 *     Reserve (all or I / II / III / 1 / 2 / 3), and Black Label.
 *   - "XLT" matches "XLT" or "XLT 302A", NEVER "XL"
 *   - "XL" matches "XL", NEVER "XLT" or "XLE"
 *   - "ST" matches "ST", NEVER "STX", "ST-Line", or "Mustang"
 */
export function doesVehicleMatchTrim(targetTrim, vehicle) {
  const cleanTrim = String(targetTrim || '')
    .replace(/[®™]/g, '')
    .trim();
  if (!cleanTrim) return true;

  const vehIsLincoln = isLincolnContext({
    make: vehicle?.make,
    model: vehicle?.model,
    title: vehicle?.title,
    trim: vehicle?.trim,
  });
  const targetLincolnDesc = parseLincolnTrimDescriptor(cleanTrim, {
    isLincoln: vehIsLincoln,
    exactOnly: true,
  });

  if (vehIsLincoln && targetLincolnDesc) {
    const resolvedVehTrim = extractLincolnGranularTrim(vehicle);
    const vehDesc = parseLincolnTrimDescriptor(resolvedVehTrim, { isLincoln: true });
    if (!vehDesc || vehDesc.family !== targetLincolnDesc.family) {
      return false;
    }
    if (targetLincolnDesc.level != null) {
      return vehDesc.level === targetLincolnDesc.level;
    }
    return true;
  }

  // If user specifically asked for a granular Lincoln level (e.g. "Premiere II" / "Premier 2" / "Reserve III")
  // and the candidate vehicle is NOT a Lincoln, reject immediately!
  const anyLincolnGranular = parseLincolnTrimDescriptor(cleanTrim, {
    isLincoln: true,
    exactOnly: true,
  });
  if (anyLincolnGranular && anyLincolnGranular.level != null && !vehIsLincoln) {
    return false;
  }

  const vTrimClean = String(vehicle?.trim || '')
    .replace(/[®™]/g, '')
    .trim();
  const vTitleClean = String(vehicle?.title || '')
    .replace(/[®™]/g, '')
    .trim();

  const escaped = cleanTrim
    .replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
    .replace(/[\s-]+/g, '[\\s-]+');

  // Guard against hyphenated suffix collisions like "ST" matching "ST-Line" or "EX" matching "EX-L"
  const boundaryRegex = new RegExp(`\\b${escaped}\\b(?![-\\w])`, 'i');

  if (vTrimClean) {
    return boundaryRegex.test(vTrimClean) || boundaryRegex.test(vTitleClean);
  }

  return boundaryRegex.test(vTitleClean);
}

export function doesVehicleMatchCabStyle(targetCabStyle, vehicle) {
  if (!targetCabStyle) return true;
  const vCab =
    vehicle?.cabStyle ||
    extractCabStyleFromText(
      `${vehicle?.bodyStyle || ''} ${vehicle?.title || ''} ${vehicle?.commentsSummary || ''}`
    );
  return vCab === targetCabStyle;
}

export function doesVehicleMatchDoors(targetDoors, vehicle) {
  const cleanTarget = normalizeDoorsInput(targetDoors);
  if (!cleanTarget) return true;
  const vDoors =
    normalizeDoorsInput(vehicle?.doors) ||
    extractDoorsFromVehicle(
      vehicle,
      vehicle?.fullCommentsSearchText || vehicle?.commentsSummary || ''
    );
  if (!vDoors) return false;
  if (cleanTarget === '5') {
    const bodyHay = `${vehicle?.bodyStyle || ''} ${vehicle?.bodyType || ''} ${vehicle?.title || ''}`;
    return vDoors === '5' || (vDoors === '4' && /\b(?:hatchback|sportback|liftback|5[-\s]*dr)\b/i.test(bodyHay));
  }
  return vDoors === cleanTarget;
}

export function doesVehicleMatchEngine(targetEngineSpec, vehicle) {
  if (!targetEngineSpec) return true;
  const hay = `${vehicle?.engine || ''} ${vehicle?.fuelType || ''} ${vehicle?.title || ''} ${(
    vehicle?.highlights || []
  ).join(' ')} ${vehicle?.fullCommentsSearchText || vehicle?.commentsSummary || ''}`.toLowerCase();

  const spec = targetEngineSpec.toLowerCase();
  if (spec === 'v8') {
    return /\bv8\b|\b8\s*cylinder\b|\b5\.0\s*l?\b|\b7\.3\s*l?\b|\b6\.8\s*l?\b|\b6\.2\s*l?\b/i.test(
      hay
    );
  }
  if (spec === 'v6') {
    return /\bv6\b|\b6\s*cylinder\b|\b3\.5\s*l?\b|\b2\.7\s*l?\b|\becoboost\b/i.test(hay);
  }
  if (spec === 'diesel') {
    return /\bdiesel\b|\bpower\s*stroke\b|\bduramax\b|\bcummins\b|\b6\.7\s*l?\b/i.test(hay);
  }
  if (spec === 'hybrid') {
    return /\bhybrid\b|\bpower\s*boost\b/i.test(hay);
  }
  if (spec === 'phev') {
    return /\bplug[\s-]*in\s+hybrid\b|\bphev\b/i.test(hay);
  }
  if (spec === 'ecoboost') {
    return /\becoboost\b|\bturbo\b|\bv6\s+cylinder\b/i.test(hay);
  }
  if (spec.endsWith('l')) {
    const num = spec.slice(0, -1).replace('.', '\\.');
    return new RegExp(`\\b${num}\\s*l?\\b`, 'i').test(hay);
  }
  return hay.includes(spec);
}

function doesSingleColorMatchVehicle(singleColorLower, vColorLower) {
  if (!singleColorLower) return true;
  if (singleColorLower === 'gray' || singleColorLower === 'grey') {
    return (
      vColorLower.includes('gray') ||
      vColorLower.includes('grey') ||
      vColorLower.includes('slate') ||
      vColorLower.includes('magnetic') ||
      vColorLower.includes('carbonized') ||
      vColorLower.includes('charcoal') ||
      vColorLower.includes('graphite')
    );
  }
  if (singleColorLower === 'white') {
    return (
      vColorLower.includes('white') ||
      vColorLower.includes('ivory') ||
      vColorLower.includes('pearl') ||
      vColorLower.includes('oxford')
    );
  }
  if (singleColorLower === 'black') {
    return (
      vColorLower.includes('black') ||
      vColorLower.includes('ebony') ||
      vColorLower.includes('onyx') ||
      vColorLower.includes('obsidian') ||
      vColorLower.includes('agate')
    );
  }
  if (singleColorLower === 'silver') {
    return (
      vColorLower.includes('silver') ||
      vColorLower.includes('ingot') ||
      vColorLower.includes('billet') ||
      vColorLower.includes('aluminum')
    );
  }
  if (singleColorLower === 'blue') {
    return (
      vColorLower.includes('blue') ||
      vColorLower.includes('navy') ||
      vColorLower.includes('azure') ||
      vColorLower.includes('cobalt') ||
      vColorLower.includes('sapphire') ||
      vColorLower.includes('antimatter') ||
      vColorLower.includes('velocity')
    );
  }
  if (singleColorLower === 'red') {
    return (
      vColorLower.includes('red') ||
      vColorLower.includes('crimson') ||
      vColorLower.includes('ruby') ||
      vColorLower.includes('scarlet') ||
      vColorLower.includes('maroon') ||
      vColorLower.includes('burgundy')
    );
  }
  if (singleColorLower === 'burgundy') {
    return (
      vColorLower.includes('burgundy') ||
      vColorLower.includes('maroon') ||
      vColorLower.includes('crimson') ||
      vColorLower.includes('wine') ||
      vColorLower.includes('merlot')
    );
  }
  if (singleColorLower === 'green') {
    return (
      vColorLower.includes('green') ||
      vColorLower.includes('olive') ||
      vColorLower.includes('emerald') ||
      vColorLower.includes('forest') ||
      vColorLower.includes('sage') ||
      vColorLower.includes('eruption')
    );
  }
  if (singleColorLower === 'brown') {
    return (
      vColorLower.includes('brown') ||
      vColorLower.includes('bronze') ||
      vColorLower.includes('copper') ||
      vColorLower.includes('mocha') ||
      vColorLower.includes('espresso') ||
      vColorLower.includes('kodiak') ||
      vColorLower.includes('mahogany')
    );
  }
  if (singleColorLower === 'tan') {
    return (
      vColorLower.includes('tan') ||
      vColorLower.includes('beige') ||
      vColorLower.includes('sand') ||
      vColorLower.includes('dune') ||
      vColorLower.includes('cashmere') ||
      vColorLower.includes('terrain')
    );
  }
  if (singleColorLower === 'gold') {
    return (
      vColorLower.includes('gold') ||
      vColorLower.includes('champagne') ||
      vColorLower.includes('amber')
    );
  }
  return vColorLower.includes(singleColorLower);
}

export function doesVehicleMatchColor(targetColor, vehicle) {
  const colors = parseExteriorColors(targetColor);
  if (colors.length === 0) return true;
  const vColor = String(vehicle?.exteriorColor || '').toLowerCase();
  if (!vColor) return false;
  return colors.some((c) => doesSingleColorMatchVehicle(c.toLowerCase(), vColor));
}

export function doesVehicleMatchStrictPackages(strictPackages, vehicle) {
  if (!Array.isArray(strictPackages) || strictPackages.length === 0) return true;
  const hay = `${vehicle?.title || ''} ${vehicle?.trim || ''} ${(vehicle?.highlights || []).join(
    ' '
  )} ${vehicle?.fullCommentsSearchText || vehicle?.commentsSummary || ''}`;

  for (const label of strictPackages) {
    const rule = STRICT_PACKAGE_RULES.find((r) => r.label === label);
    if (rule && !rule.matchRegex.test(hay)) {
      return false;
    }
  }
  return true;
}

export function normalizeTransmissionSpec(raw) {
  const s = String(raw ?? '').trim().toLowerCase();
  if (!s || s === 'any' || s === 'all' || s === 'either') {
    return 'Any';
  }
  if (
    s === 'manual' ||
    s === 'mt' ||
    s === 'm/t' ||
    s === 'stick' ||
    s === 'stick shift' ||
    s === 'standard' ||
    s === 'manual transmission'
  ) {
    return 'Manual';
  }
  if (
    s === 'automatic' ||
    s === 'auto' ||
    s === 'at' ||
    s === 'a/t' ||
    s === 'cvt' ||
    s === 'ecvt' ||
    s === 'automatic transmission'
  ) {
    return 'Automatic';
  }
  const classified = classifyTransmissionString(s);
  return classified || 'Any';
}

export function formatTransmissionLabel(raw) {
  const norm = normalizeTransmissionSpec(raw);
  if (norm === 'Manual') return 'Manual Transmission';
  if (norm === 'Automatic') return 'Automatic Transmission';
  return '';
}

export function extractTransmissionFromText(text) {
  const raw = String(text || '').trim();
  if (!raw) return '';
  const cleaned = raw
    .replace(
      /\b(?:auto[\s-]*shift\s+manual|automatic\s*w\/?\s*manual(?:\s+shift)?|manual\s+shift\s+mode|shiftable\s+automatic|owner'?s\s+manual|owners\s+manual|service\s+manual|manual\s+(?:tilt|telescop\w*|fold\w*|mirror\w*|seat\w*|lumbar|window\w*|lock\w*|climate|air|a\/c|liftgate|tailgate|sliding|sunshade|regen\w*|mode|leveling))\b/gi,
      ' '
    )
    .trim();
  if (!cleaned) return '';

  const hasAuto =
    /\b(?:\d{1,2}[\s-]*speed\s+auto(?:matic)?|automatic\s+transmission|auto(?:matic)?\s+trans(?:mission)?|continuously\s+variable|\be?cvt\b|torqshift|selectshift|powershift|dual[\s-]*clutch|\ba\/t\b|\bautomatic\b)\b/i.test(
      cleaned
    );
  const hasManual =
    /\b(?:[4567][\s-]*speed\s+manual|[4567][\s-]*spd\s+manual|manual\s+trans(?:mission)?|manual\s+gearbox|stick\s*shift|standard\s+transmission|\bm\/t\b|\bmanual\b)\b/i.test(
      cleaned
    );

  if (hasManual && !hasAuto) return 'Manual';
  if (hasAuto && !hasManual) return 'Automatic';
  return '';
}

export function classifyTransmissionString(rawTrans) {
  const s = String(rawTrans || '').trim();
  if (!s) return '';
  const upper = s.toUpperCase();
  if (['N/A', 'NA', 'NULL', 'NONE', 'UNSPECIFIED', 'UNKNOWN'].includes(upper)) {
    return '';
  }
  if (upper === 'A' || upper === 'AT' || upper === 'A/T') return 'Automatic';
  if (upper === 'M' || upper === 'MT' || upper === 'M/T') return 'Manual';

  if (
    /auto[\s-]*shift\s+manual|automatic\s*w\/?\s*manual|manual\s+shift\s+mode|shiftable\s+automatic|automated\s+manual|dual[\s-]*clutch|\bdct\b|\bpdk\b|\bdsg\b|selectshift|shiftronic|tiptronic|steptronic|geartronic|sportronic|torqshift/i.test(
      s
    )
  ) {
    return 'Automatic';
  }

  if (
    /\bauto(?:matic)?\b|\be?cvt[\w-]*\b|continuously\s+variable|\bvariable\b|direct[\s-]*drive|single[\s-]*speed|\b1[\s-]*speed\b|\ba\/t\b|hydramatic/i.test(
      s
    )
  ) {
    return 'Automatic';
  }

  if (/\bmanual\b|\b[4567][\s-]*spd\s*mt\b|\bm\/t\b|stick\s*shift|\btremec\b|\bgetrag\b/i.test(s)) {
    return 'Manual';
  }

  return '';
}

export function classifyVehicleTransmission(vehicle) {
  const directRaw = String(
    vehicle?.transmission ??
      vehicle?.VehicleTransmission ??
      vehicle?.VehicleTrans ??
      vehicle?.Transmission ??
      ''
  ).trim();
  const directClass = classifyTransmissionString(directRaw);
  if (directClass) return directClass;

  const fuelAndModel = `${vehicle?.fuelType || ''} ${vehicle?.VehicleFuelType || ''} ${
    vehicle?.model || ''
  } ${vehicle?.title || ''}`.toLowerCase();
  if (
    /\belectric\b|\bbev\b|\bmach[\s-]*e\b|\bf[\s-]*150\s+lightning\b|\bequinox\s+ev\b|\bblazer\s+ev\b|\bsilverado\s+ev\b|\bioniq\s*[569]\b|\bev[69]\b/i.test(
      fuelAndModel
    ) &&
    !/hybrid|phev|gas/i.test(fuelAndModel)
  ) {
    return 'Automatic';
  }

  const hl = Array.isArray(vehicle?.highlights) ? vehicle.highlights.join(' ') : '';
  const textHay = `${vehicle?.title || ''} ${hl} ${
    vehicle?.fullCommentsSearchText || vehicle?.commentsSummary || ''
  }`.trim();
  if (!textHay) return '';

  const strippedHay = textHay.replace(
    /\b(?:auto[\s-]*shift\s+manual|automatic\s*w\/?\s*manual(?:\s+shift)?|manual\s+shift\s+mode|owner'?s\s+manual|owners\s+manual|service\s+manual|manual\s+(?:tilt|telescop\w*|fold\w*|mirror\w*|seat\w*|lumbar|window\w*|lock\w*|climate|air|a\/c|liftgate|tailgate|sliding|sunshade|regen\w*|mode|leveling))\b/gi,
    ' '
  );

  if (
    /\b(?:[4567][\s-]*speed\s+manual|[4567][\s-]*spd\s+manual|manual\s+transmission|manual\s+trans\b|\btremec\b|\bgetrag\b|\bstick\s*shift\b|\bm\/t\b)/i.test(
      strippedHay
    )
  ) {
    return 'Manual';
  }

  if (
    /\b(?:\d{1,2}[\s-]*speed\s+(?:shiftable\s+|electronic\s+)?auto(?:matic)?|auto[\s-]*shift\s+manual|automatic\s*w\/?\s*manual|automatic\s+transmission|\be?cvt\b|continuously\s+variable|torqshift|selectshift|1[\s-]*speed\s+direct[\s-]*drive)/i.test(
      textHay
    )
  ) {
    return 'Automatic';
  }

  return '';
}

export function doesVehicleMatchTransmission(targetTransmission, vehicle) {
  const normTarget = normalizeTransmissionSpec(targetTransmission);
  if (normTarget === 'Any') return true;
  const vehClass = classifyVehicleTransmission(vehicle);
  if (normTarget === 'Manual') {
    return vehClass === 'Manual';
  }
  if (normTarget === 'Automatic') {
    if (vehClass === 'Manual') return false;
    if (vehClass === 'Automatic') return true;
    const makeModel = `${vehicle?.make || ''} ${vehicle?.model || ''} ${
      vehicle?.title || ''
    }`.toLowerCase();
    if (
      /\b(?:lincoln|nautilus|aviator|navigator|corsair|f[\s-]*150|f[\s-]*250|f[\s-]*350|f[\s-]*450|expedition|explorer|escape|edge|maverick|bronco\s+sport|equinox|tahoe|suburban|traverse|silverado|sierra|yukon|telluride|palisade|sorento|sportage|tucson|santa\s+fe|rogue|murano|pathfinder|armada|highlander|rav4|sienna|pilot|cr[\s-]*v|odyssey|passport|ridgeline|cx[\s-]*(?:30|5|50|70|90))\b/i.test(
        makeModel
      )
    ) {
      return true;
    }
    return false;
  }
  return true;
}

export const VEHICLE_TYPE_VALUES = ['Car', 'SUV', 'Truck', 'Van'];

export function normalizeVehicleTypeSpec(raw) {
  const s = String(raw || '')
    .trim()
    .toLowerCase();
  if (!s || s === 'any' || s === 'all' || s === 'any type' || s === 'any vehicle type') {
    return 'Any';
  }
  if (
    /^(?:car|cars|sedan|sedans|coupe|coupes|hatchback|hatchbacks|convertible|convertibles|wagon|wagons|sportback|fastback|roadster|passenger\s+car|sports\s+car)$/i.test(
      s
    )
  ) {
    return 'Car';
  }
  if (/^(?:suv|suvs|cuv|cuvs|crossover|crossovers|sport\s+utility(?:\s+vehicle)?)$/i.test(s)) {
    return 'SUV';
  }
  if (/^(?:truck|trucks|pickup|pickups|pick[\s-]*up|pickup\s+trucks?)$/i.test(s)) {
    return 'Truck';
  }
  if (
    /^(?:van|vans|minivan|minivans|mini[\s-]*vans?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|commercial\s+vans?)$/i.test(
      s
    )
  ) {
    return 'Van';
  }
  return 'Any';
}

export function vehicleTypeToCosmosBodyTypeQuery(rawType) {
  const norm = normalizeVehicleTypeSpec(rawType);
  switch (norm) {
    case 'Car':
      return 'Sedan,Coupe,Hatchback,Convertible';
    case 'SUV':
      return 'SUV,Crossover';
    case 'Truck':
      return 'Truck - Crew Cab,Truck - Extended Cab,Truck - Regular Cab';
    case 'Van':
      return 'Van,Minivan,Cargo Van';
    default:
      return '';
  }
}

const VAN_MODEL_REGEX =
  /\b(?:e[\s-]*transit|transit(?:\s+connect|\s+cargo|\s+crew|\s+passenger|\s+wagon)?|econoline|e[\s-]*150|e[\s-]*250|e[\s-]*350|e[\s-]*450|windstar|freestar|aerostar|savana|express|astro|uplander|venture|odyssey|sienna|pacifica|voyager|town\s*(?:&|and)\s*country|grand\s+caravan|caravan|carnival|sedona|sprinter|metris|promaster(?:\s+city)?|nv\s*1500|nv\s*2500|nv\s*3500|nv200|quest|id\.?\s*buzz)\b/i;

const TRUCK_MODEL_REGEX =
  /\b(?:f[\s-]*150|f[\s-]*250|f[\s-]*350|f[\s-]*450|f[\s-]*550|f[\s-]*600|f[\s-]*650|f[\s-]*750|super\s*duty|maverick|ranger|sport\s+trac|silverado|colorado|avalanche|s[\s-]*10|sierra|canyon|hummer\s+ev\s+pickup|ram\s*(?:1500|2500|3500|4500|5500|pickup|trx|rho)|dakota|gladiator|santa\s+cruz|tacoma|tundra|frontier|titan|ridgeline|cybertruck|r1t|b[\s-]*2300|b[\s-]*3000|b[\s-]*4000)\b/i;

const SUV_MODEL_REGEX =
  /\b(?:mach[\s-]*e|corolla\s+cross|ecosport|escape|bronco(?:\s+sport)?|edge|explorer|expedition|flex|freestyle|excursion|corsair|nautilus|aviator|navigator|mkc|mkx|mkt|trax|trailblazer|equinox|blazer|traverse|tahoe|suburban|captiva|tracker|encore(?:\s+gx)?|envista|envision|enclave|terranza|terrain|acadia|yukon|hummer\s+ev\s+suv|venue|kona|tucson|santa\s+fe|palisade|ioniq\s*[59]|nexo|cx[\s-]*3|cx[\s-]*30|cx[\s-]*5|cx[\s-]*50|cx[\s-]*7|cx[\s-]*70|cx[\s-]*9|cx[\s-]*90|mx[\s-]*30|tribute|kicks|rogue(?:\s+sport)?|murano|pathfinder|armada|ariya|xterra|juke|wrangler|cherokee|grand\s+cherokee|compass|renegade|patriot|liberty|commander|wagoneer|grand\s+wagoneer|durango|hornet|journey|nitro|rav4|highlander|grand\s+highlander|4runner|sequoia|venza|land\s+cruiser|bz4x|c[\s-]*hr|fj\s+cruiser|hr[\s-]*v|cr[\s-]*v|passport|pilot|prologue|crosstour|element|soul|seltos|sportage|sorento|telluride|niro|ev6|ev9|crosstrek|forester|outback|ascent|solterra|taos|tiguan|atlas(?:\s+cross\s+sport)?|id\.?\s*4|gv60|gv70|gv80|xt4|xt5|xt6|escalade|lyriq|optiq|vistiq|rdx|mdx|zdx|adx|ux\s*\d*|nx\s*\d*|rx\s*\d*|gx\s*\d*|tx\s*\d*|lx\s*\d*|rz\s*\d*|qx30|qx50|qx55|qx60|qx80|x1|x2|x3|x4|x5|x6|x7|ix|gla|glb|glc|gle|gls|eqb|eqe\s+suv|eqs\s+suv|g[\s-]*550|g[\s-]*63|q3|q4|q5|q7|q8|sq5|sq7|sq8|xc40|xc60|xc90|ex30|ex90|macan|cayenne|range\s+rover|defender|discovery|velar|evoque|f[\s-]*pace|e[\s-]*pace|i[\s-]*pace|r1s|model\s+[xy])\b/i;

const CAR_MODEL_REGEX =
  /\b(?:mustang|fusion|focus|fiesta|taurus|crown\s+victoria|five\s+hundred|ford\s+gt|mkz|continental|town\s+car|zephyr|malibu|impala|camaro|corvette|cruze|sonic|spark|bolt\s+ev|volt|cobalt|aveo|monte\s+carlo|cavalier|elantra|sonata|accent|veloster|ioniq\s*6|azera|genesis\s+coupe|tiburon|mazda\s*3|mazda3|mazda\s*6|mazda6|mazda\s*2|mazda2|mx[\s-]*5|miata|rx[\s-]*8|versa|sentra|altima|maxima|leaf|350z|370z|gt[\s-]*r|charger|challenger|chrysler\s+300|dart|avenger|caliber|neon|viper|chrysler\s+200|sebring|pt\s+cruiser|corolla|camry|prius|crown|avalon|yaris|gr86|supra|mirai|celica|solara|civic|accord|insight|fit|prelude|s2000|cr[\s-]*z|forte|k4|k5|optima|rio|stinger|cadenza|k900|impreza|legacy|wrx|brz|jetta|passat|golf|gti|arteon|beetle|cc|eos|g70|g80|g90|ct4|ct5|ct6|ats|cts|xts|integra|tlx|ilx|tsx|rsx|is\s*\d+|es\s*\d+|gs\s*\d+|ls\s*\d+|rc\s*\d+|lc\s*\d+|q50|q60|g35|g37|model\s+[3s]|taycan|panamera|911|718|boxster|cayman)\b/i;

export function classifyVehicleType(vehicle = {}) {
  if (!vehicle || typeof vehicle !== 'object') return '';
  const bodyRaw = `${vehicle.bodyType || ''} ${vehicle.bodyStyle || ''}`.trim();
  const modelText = `${vehicle.make || ''} ${vehicle.model || ''} ${vehicle.title || ''} ${
    vehicle.trim || ''
  }`.trim();

  // 1. Explicit DMS BodyType / BodyStyle keywords (ignoring 1-char codes like "C")
  if (/\b(?:minivan|mini[\s-]*van|cargo\s+van|passenger\s+van|work\s+van|van)\b/i.test(bodyRaw)) {
    return 'Van';
  }
  if (
    /\b(?:truck|pickup|pick[\s-]*up|crew\s+cab|super\s*crew|super\s*cab|regular\s+cab|extended\s+cab|double\s+cab|quad\s+cab|mega\s+cab|king\s+cab|chassis\s+cab|cutaway)\b/i.test(
      bodyRaw
    )
  ) {
    return 'Truck';
  }
  if (/\b(?:suv|sport\s+utility|crossover|cuv)\b/i.test(bodyRaw)) {
    return 'SUV';
  }
  if (
    /\b(?:sedan|coupe|hatchback|convertible|cabriolet|roadster|fastback|sportback|liftback|notchback|hardtop|saloon|passenger\s+car)\b/i.test(
      bodyRaw
    )
  ) {
    return 'Car';
  }

  // 2. Bed length / Cab style structural truck signals
  if (String(vehicle.bedLength || '').trim() || String(vehicle.cabStyle || '').trim()) {
    return 'Truck';
  }

  // 3. Model-level ground truth (covers in-transit units with blank/1-char DMS BodyType & stored matches)
  if (VAN_MODEL_REGEX.test(modelText)) return 'Van';
  if (TRUCK_MODEL_REGEX.test(modelText)) return 'Truck';
  if (SUV_MODEL_REGEX.test(modelText)) return 'SUV';
  if (CAR_MODEL_REGEX.test(modelText)) return 'Car';

  // 4. Secondary title/comments keywords & wagon fallback
  const fullText = `${modelText} ${bodyRaw}`;
  if (/\b(?:cargo\s+van|passenger\s+van|minivan)\b/i.test(fullText)) return 'Van';
  if (/\b(?:pickup|crew\s+cab|supercrew|supercab|regular\s+cab)\b/i.test(fullText)) return 'Truck';
  if (/\b(?:sport\s+utility|crossover|\bsuv\b)\b/i.test(fullText)) return 'SUV';
  if (/\b(?:sedan|coupe|hatchback|convertible|wagon)\b/i.test(fullText)) return 'Car';

  return '';
}

export function doesVehicleMatchVehicleType(targetVehicleType, vehicle) {
  const normTarget = normalizeVehicleTypeSpec(targetVehicleType);
  if (normTarget === 'Any') return true;
  const classified = classifyVehicleType(vehicle);
  if (!classified) return false;
  return classified === normTarget;
}

export function extractVehicleTypeFromText(
  text = '',
  { resolvedMake = '', resolvedModel = '' } = {}
) {
  const s = String(text || '').trim();
  if (!s) return '';

  const matchedTypes = new Set();

  if (
    /\b(?:minivans?|mini[\s-]*vans?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|commercial\s+vans?|sprinter\s+vans?|vans?)\b/i.test(
      s
    )
  ) {
    matchedTypes.add('Van');
  }
  if (/\b(?:pickup\s+trucks?|pickups?|pick[\s-]*ups?|trucks?)\b/i.test(s)) {
    matchedTypes.add('Truck');
  }
  if (/\b(?:suvs?|cuvs?|crossovers?|sport\s+utility(?:\s+vehicles?)?)\b/i.test(s)) {
    matchedTypes.add('SUV');
  }
  if (
    /\b(?:sedans?|coupes?|hatchbacks?|convertibles?|sportbacks?|fastbacks?|roadsters?|station\s+wagons?|wagons?)\b/i.test(
      s
    )
  ) {
    matchedTypes.add('Car');
  } else if (/\bcars?\b(?!\s*(?:play\b|fax\b|seat\b|seats\b|wash\b))/i.test(s)) {
    // Only treat generic "car" / "cars" as Vehicle Type = Car when no conflicting SUV/Truck/Van model is named
    const modelType = resolvedModel
      ? classifyVehicleType({ make: resolvedMake, model: resolvedModel })
      : '';
    if (!modelType || modelType === 'Car') {
      matchedTypes.add('Car');
    }
  }

  if (matchedTypes.size === 1) {
    return [...matchedTypes][0];
  }
  return '';
}

const NL_QUERY_STOPWORDS = new Set([
  'a', 'an', 'the', 'and', 'or', 'with', 'without', 'in', 'on', 'at', 'for',
  'to', 'of', 'by', 'from', 'under', 'over', 'below', 'above', 'between',
  'around', 'about', 'less', 'more', 'than', 'up', 'max', 'min', 'maximum',
  'minimum', 'price', 'priced', 'budget', 'miles', 'mileage', 'mi', 'only',
  'any', 'all', 'looking', 'want', 'wants', 'need', 'needs', 'search', 'find',
  'show', 'me', 'vehicle', 'vehicles', 'auto', 'autos', 'preston', 'inventory',
  'stock', 'available', 'edition', 'package', 'pkg', 'trim', 'model', 'year',
  'years', 'newer', 'older', 'least', 'starting',
]);

export function extractUnmatchedQueryKeywords(rawNotes, parsedSpec = null) {
  const s = String(rawNotes || '').trim();
  if (!s) return [];
  const spec = parsedSpec || parseNaturalLanguageCriteria({ notes: s });
  const strictText = splitClauses(s)
    .filter((c) => !isPreferenceClause(c))
    .join(' ');
  let working = strictText.toLowerCase();

  // Blank out structured price, mileage, year, bed, door, cab, condition, drivetrain, transmission, vehicleType, engine, package, location, color
  working = working
    .replace(
      /(?:between\s+|from\s+)?(?:\$\s*)?\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\s*(?:to|and|through|thru|[-–—])\s*(?:\$\s*)?\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\b/gi,
      ' '
    )
    .replace(
      /(?:\b(?:under|below|over|above|max|min|maximum|minimum|up\s+to|less\s+than|more\s+than|no\s+more\s+than|around|budget(?:\s+of)?|at\s+least|starting\s+(?:at|from)|priced?\s+from)\s*)?(?:\$\s*)?\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)\b/gi,
      ' '
    )
    .replace(/\$\s*\d+(?:,\d{3})*(?:\.\d+)?\s*\+?/gi, ' ')
    .replace(
      /(?:under|below|less\s+than|max|up\s+to|<=?)?\s*\d{1,3}(?:,\d{3})*\s*k?\s*(?:miles?|mi\.?)\b/gi,
      ' '
    )
    .replace(/\b20[0-3]\d\s*(?:[-–—]|to|through|thru)\s*20[0-3]\d\b/gi, ' ')
    .replace(/\b(?:199\d|20[0-3]\d)\+?\b/gi, ' ')
    .replace(
      /\b(?:\d(?:\.\d+)?|\d[\s-]*[13]\/[24])\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)?\b/gi,
      ' '
    )
    .replace(/\b(?:short|long)\s+(?:pickup\s+)?(?:bed|box)\b/gi, ' ')
    .replace(/\b[2345][\s-]*(?:doors?|dr)\b/gi, ' ')
    .replace(
      /\b(?:regular\s+cab|reg\s+cab|single\s+cab|super\s*cab|extended\s+cab|super\s*crew|crew\s+cab|quad\s+cab|mega\s+cab|double\s+cab|king\s+cab)\b/gi,
      ' '
    )
    .replace(/\b(?:certified\s+pre-?owned|pre-?owned|certified|cpo|used|new)\b/gi, ' ')
    .replace(
      /\b(?:all[\s-]wheel[\s-]drive|four[\s-]wheel[\s-]drive|4[\s-]wheel[\s-]drive|front[\s-]wheel[\s-]drive|rear[\s-]wheel[\s-]drive|4wd|4x4|awd|fwd|rwd|2wd|4x2)\b/gi,
      ' '
    )
    .replace(
      /\b(?:automatic\s+transmission|manual\s+transmission|stick\s*shift|automatic|manual|e?cvt)\b/gi,
      ' '
    )
    .replace(
      /\b(?:sport\s+utility(?:\s+vehicles?)?|pickup\s+trucks?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|commercial\s+vans?|minivans?|mini[\s-]*vans?|pickups?|pick[\s-]*ups?|trucks?|suvs?|cuvs?|crossovers?|vans?|sedans?|coupes?|hatchbacks?|convertibles?|wagons?|cars?)\b/gi,
      ' '
    );

  if (spec.engineSpec) {
    working = working.replace(
      /\b(?:plug[\s-]*in\s+hybrid|phev|power\s*boost|ecoboost|power\s*stroke|duramax|cummins|hybrid|diesel|v8|v6|\d\.\d\s*l?)\b/gi,
      ' '
    );
  }

  for (const loc of LOCATION_KEYWORDS) {
    working = working.split(loc.toLowerCase()).join(' ');
  }

  for (const rule of STRICT_PACKAGE_RULES) {
    working = working.replace(rule.regex, ' ');
  }

  const colors = parseExteriorColors(spec.exteriorColors || spec.exteriorColor);
  if (colors.length > 0) {
    for (const sc of SPECIFIC_COLORS) {
      working = working.split(sc).join(' ');
    }
    for (const bc of BASIC_COLORS) {
      working = working.replace(new RegExp(`\\b${bc}\\b`, 'gi'), ' ');
    }
  }

  const blankPhrase = (phrase) => {
    const p = String(phrase || '').trim().toLowerCase();
    if (!p) return;
    const escaped = p.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/[\s-]+/g, '[\\s+-]*');
    working = working.replace(new RegExp(`\\b${escaped}\\b`, 'gi'), ' ');
  };

  if (spec.make) {
    blankPhrase(spec.make);
    const aliases = KNOWN_MAKES[spec.make] || [];
    for (const a of aliases) blankPhrase(a);
  }
  if (spec.model) {
    blankPhrase(spec.model);
  }
  if (spec.trim) {
    blankPhrase(spec.trim);
  }

  const tokens = working
    .split(/[^a-z0-9-]+/i)
    .map((t) => t.replace(/^-+|-+$/g, '').toLowerCase())
    .filter((t) => t.length >= 2 && !NL_QUERY_STOPWORDS.has(t) && !/^\d+$/.test(t));

  return [...new Set(tokens)];
}

export function doesVehicleMatchResidualKeywords(keywords, vehicle) {
  if (!Array.isArray(keywords) || keywords.length === 0) return true;
  const hl = Array.isArray(vehicle?.highlights) ? vehicle.highlights.join(' ') : '';
  const hay = [
    vehicle?.title || '',
    vehicle?.make || '',
    vehicle?.model || '',
    vehicle?.trim || '',
    vehicle?.bodyStyle || '',
    vehicle?.bodyType || '',
    vehicle?.exteriorColor || '',
    vehicle?.interiorColor || '',
    vehicle?.engine || '',
    vehicle?.fuelType || '',
    vehicle?.drivetrain || '',
    vehicle?.transmission || '',
    vehicle?.location || '',
    vehicle?.vin || '',
    vehicle?.stockNumber || '',
    hl,
    vehicle?.fullCommentsSearchText || '',
    vehicle?.commentsSummary || '',
  ]
    .join(' ')
    .toLowerCase();
  const compactHay = hay.replace(/[^a-z0-9]+/g, '');

  for (const kw of keywords) {
    const clean = String(kw || '').trim().toLowerCase();
    if (!clean) continue;
    if (hay.includes(clean)) continue;
    const compactKw = clean.replace(/[^a-z0-9]+/g, '');
    if (compactKw.length >= 3 && compactHay.includes(compactKw)) continue;
    return false;
  }
  return true;
}

export function buildNaturalLanguageSearchPreviewChips(rawQuery) {
  const s = String(rawQuery || '').trim();
  if (!s) return [];
  const spec = parseNaturalLanguageCriteria({ notes: s });
  const chips = [];
  if (spec.condition && spec.condition !== 'Any') chips.push(`Condition: ${spec.condition}`);
  if (spec.vehicleType && spec.vehicleType !== 'Any') chips.push(`Type: ${spec.vehicleType}`);
  if (spec.minYear && spec.maxYear) {
    chips.push(`Year: ${spec.minYear === spec.maxYear ? spec.minYear : `${spec.minYear}–${spec.maxYear}`}`);
  } else if (spec.minYear) {
    chips.push(`Year: ${spec.minYear}+`);
  } else if (spec.maxYear) {
    chips.push(`Year: Up to ${spec.maxYear}`);
  }
  if (spec.make) chips.push(`Make: ${spec.make}`);
  if (spec.model) chips.push(`Model: ${spec.model}`);
  if (spec.trim) chips.push(`Trim: ${spec.trim}`);
  if (spec.drivetrain && spec.drivetrain !== 'Any') chips.push(`Drivetrain: ${spec.drivetrain}`);
  if (spec.transmission && spec.transmission !== 'Any') chips.push(`Transmission: ${spec.transmission}`);
  if (spec.exteriorColor) chips.push(`Color: ${spec.exteriorColor}`);
  if (spec.minPrice && spec.maxPrice) {
    chips.push(`Price: $${Math.round(spec.minPrice).toLocaleString()}–$${Math.round(spec.maxPrice).toLocaleString()}`);
  } else if (spec.minPrice) {
    chips.push(`Min Price: $${Math.round(spec.minPrice).toLocaleString()}`);
  } else if (spec.maxPrice) {
    chips.push(`Max Price: $${Math.round(spec.maxPrice).toLocaleString()}`);
  }
  if (spec.maxMileage) chips.push(`Max Miles: ${spec.maxMileage} mi`);
  const residual = extractUnmatchedQueryKeywords(s, spec);
  for (const kw of residual) {
    chips.push(`Keyword: ${kw}`);
  }
  return chips;
}


