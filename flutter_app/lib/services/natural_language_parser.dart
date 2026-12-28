/// Shared Natural-Language Vehicle Criteria Parser & Strict Specification Matcher
/// for Preston Motor Guest Scout (Web, Android, & Googlebook).
///
/// Understands multi-sentence and shorthand natural language vehicle queries such as:
///   "Ford F150. 6.5ft bed. XLT."
///   "Used 2022-2024 Ford F-250 Lariat Crew Cab 6.75ft bed diesel under \$65k"
///   "New Ford Bronco Badlands 4x4"
/// and enforces strict matching on every parsed structural criterion (Make, Model,
/// Trim with word boundaries, Bed Length, Cab Style, Engine/Fuel, Year, Price,
/// Mileage, Condition, Drivetrain, Exterior Color, Dealership Location, and
/// explicit Equipment/Package codes).
class NaturalLanguageVehicleParser {
  NaturalLanguageVehicleParser._();

  static const Map<String, List<String>> knownMakes = {
    'Ford': ['ford'],
    'Lincoln': ['lincoln'],
    'Hyundai': ['hyundai'],
    'Mazda': ['mazda'],
    'Nissan': ['nissan'],
    'Chevrolet': ['chevrolet', 'chevy'],
    'Jeep': ['jeep'],
    'Ram': ['ram'],
    'Dodge': ['dodge'],
    'Chrysler': ['chrysler'],
    'Toyota': ['toyota'],
    'Honda': ['honda'],
    'GMC': ['gmc'],
    'Kia': ['kia'],
    'Subaru': ['subaru'],
    'Genesis': ['genesis'],
    'Volkswagen': ['volkswagen', 'vw'],
    'BMW': ['bmw'],
    'Mercedes-Benz': ['mercedes-benz', 'mercedes'],
    'Audi': ['audi'],
    'Lexus': ['lexus'],
    'Cadillac': ['cadillac'],
    'Buick': ['buick'],
    'Acura': ['acura'],
    'INFINITI': ['infiniti'],
    'Volvo': ['volvo'],
  };

  static const List<String> locationKeywords = [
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

  static final List<({String make, String model, RegExp regex})> _modelPatterns =
      [
    // Ford
    (
      make: 'Ford',
      model: 'F-150 Lightning',
      regex: RegExp(r'\bf[\s+-]*150\s+lightning\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'F-150',
      regex: RegExp(r'\bf[\s+-]*150\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'F-250',
      regex: RegExp(
        r'\b(?:super\s+duty\s+)?f[\s+-]*250(?:\s+super\s+duty|\s+srw|\s+drw)?\b',
        caseSensitive: false,
      ),
    ),
    (
      make: 'Ford',
      model: 'F-350',
      regex: RegExp(
        r'\b(?:super\s+duty\s+)?f[\s+-]*350(?:\s+super\s+duty|\s+srw|\s+drw)?\b',
        caseSensitive: false,
      ),
    ),
    (
      make: 'Ford',
      model: 'F-450',
      regex: RegExp(
        r'\b(?:super\s+duty\s+)?f[\s+-]*450(?:\s+drw|\s+srw)?\b',
        caseSensitive: false,
      ),
    ),
    (
      make: 'Ford',
      model: 'F-550',
      regex: RegExp(
        r'\b(?:super\s+duty\s+)?f[\s+-]*550(?:\s+drw|\s+srw)?\b',
        caseSensitive: false,
      ),
    ),
    (
      make: 'Ford',
      model: 'Bronco Sport',
      regex: RegExp(r'\bbronco\s+sport\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Bronco',
      regex: RegExp(r'\bbronco\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Expedition Max',
      regex: RegExp(r'\bexpedition\s+max\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Expedition',
      regex: RegExp(r'\bexpedition\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Mustang Mach-E',
      regex: RegExp(r'\b(?:mustang\s+)?mach[\s-]*e\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Mustang',
      regex: RegExp(r'\bmustang\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Explorer',
      regex: RegExp(r'\bexplorer\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Escape',
      regex: RegExp(r'\bescape\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Edge',
      regex: RegExp(r'\bedge\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Maverick',
      regex: RegExp(r'\bmaverick\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Ranger',
      regex: RegExp(r'\branger\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Transit',
      regex: RegExp(r'\btransit\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'EcoSport',
      regex: RegExp(r'\becosport\b', caseSensitive: false),
    ),
    (
      make: 'Ford',
      model: 'Fusion',
      regex: RegExp(r'\bfusion\b', caseSensitive: false),
    ),

    // Lincoln
    (
      make: 'Lincoln',
      model: 'Navigator L',
      regex: RegExp(r'\bnavigator\s+l\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'Navigator',
      regex: RegExp(r'\bnavigator\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'Aviator',
      regex: RegExp(r'\baviator\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'Nautilus',
      regex: RegExp(r'\bnautilus\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'Corsair',
      regex: RegExp(r'\bcorsair\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'Continental',
      regex: RegExp(r'\bcontinental\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'MKZ',
      regex: RegExp(r'\bmkz\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'MKX',
      regex: RegExp(r'\bmkx\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'MKC',
      regex: RegExp(r'\bmkc\b', caseSensitive: false),
    ),
    (
      make: 'Lincoln',
      model: 'MKT',
      regex: RegExp(r'\bmkt\b', caseSensitive: false),
    ),

    // Chevrolet
    (
      make: 'Chevrolet',
      model: 'Silverado 3500HD',
      regex: RegExp(r'\bsilverado\s*3500(?:\s*hd)?\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Silverado 2500 HD',
      regex: RegExp(r'\bsilverado\s*2500(?:\s*hd)?\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Silverado 1500',
      regex: RegExp(r'\bsilverado(?:\s*1500)?\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Equinox EV',
      regex: RegExp(r'\bequinox\s+ev\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Equinox',
      regex: RegExp(r'\bequinox\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Colorado',
      regex: RegExp(r'\bcolorado\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Suburban',
      regex: RegExp(r'\bsuburban\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Tahoe',
      regex: RegExp(r'\btahoe\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Traverse',
      regex: RegExp(r'\btraverse\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Trailblazer',
      regex: RegExp(r'\btrailblazer\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Blazer',
      regex: RegExp(r'\bblazer\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Trax',
      regex: RegExp(r'\btrax\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Corvette',
      regex: RegExp(r'\bcorvette\b', caseSensitive: false),
    ),
    (
      make: 'Chevrolet',
      model: 'Malibu',
      regex: RegExp(r'\bmalibu\b', caseSensitive: false),
    ),

    // GMC
    (
      make: 'GMC',
      model: 'Sierra 3500HD',
      regex: RegExp(r'\bsierra\s*3500(?:\s*hd)?\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Sierra 2500HD',
      regex: RegExp(r'\bsierra\s*2500(?:\s*hd)?\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Sierra 1500',
      regex: RegExp(r'\bsierra(?:\s*1500)?\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Yukon XL',
      regex: RegExp(r'\byukon\s+xl\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Yukon',
      regex: RegExp(r'\byukon\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Acadia',
      regex: RegExp(r'\bacadia\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Terrain',
      regex: RegExp(r'\bterrain\b', caseSensitive: false),
    ),
    (
      make: 'GMC',
      model: 'Canyon',
      regex: RegExp(r'\bcanyon\b', caseSensitive: false),
    ),

    // Ram
    (
      make: 'Ram',
      model: '3500',
      regex: RegExp(r'\bram\s*3500\b', caseSensitive: false),
    ),
    (
      make: 'Ram',
      model: '2500',
      regex: RegExp(r'\bram\s*2500\b', caseSensitive: false),
    ),
    (
      make: 'Ram',
      model: '1500',
      regex: RegExp(r'\bram\s*1500\b', caseSensitive: false),
    ),
    (
      make: 'Ram',
      model: 'ProMaster',
      regex: RegExp(r'\bpromaster\b', caseSensitive: false),
    ),

    // Jeep
    (
      make: 'Jeep',
      model: 'Grand Cherokee L',
      regex: RegExp(r'\bgrand\s+cherokee\s+l\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Grand Cherokee',
      regex: RegExp(r'\bgrand\s+cherokee\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Cherokee',
      regex: RegExp(r'\bcherokee\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Grand Wagoneer L',
      regex: RegExp(r'\bgrand\s+wagoneer\s+l\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Grand Wagoneer',
      regex: RegExp(r'\bgrand\s+wagoneer\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Wagoneer',
      regex: RegExp(r'\bwagoneer\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Wrangler',
      regex: RegExp(r'\bwrangler\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Gladiator',
      regex: RegExp(r'\bgladiator\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Compass',
      regex: RegExp(r'\bcompass\b', caseSensitive: false),
    ),
    (
      make: 'Jeep',
      model: 'Renegade',
      regex: RegExp(r'\brenegade\b', caseSensitive: false),
    ),

    // Hyundai
    (
      make: 'Hyundai',
      model: 'Santa Cruz',
      regex: RegExp(r'\bsanta\s*cruz\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Santa Fe',
      regex: RegExp(r'\bsanta\s+fe\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Palisade',
      regex: RegExp(r'\bpalisade\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Tucson',
      regex: RegExp(r'\btucson\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Kona',
      regex: RegExp(r'\bkona\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Elantra',
      regex: RegExp(r'\belantra\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Sonata',
      regex: RegExp(r'\bsonata\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'Venue',
      regex: RegExp(r'\bvenue\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'IONIQ 5',
      regex: RegExp(r'\bioniq\s*5\b', caseSensitive: false),
    ),
    (
      make: 'Hyundai',
      model: 'IONIQ 6',
      regex: RegExp(r'\bioniq\s*6\b', caseSensitive: false),
    ),

    // Mazda
    (
      make: 'Mazda',
      model: 'CX-90',
      regex: RegExp(r'\bcx[\s-]*90\b', caseSensitive: false),
    ),
    (
      make: 'Mazda',
      model: 'CX-70',
      regex: RegExp(r'\bcx[\s-]*70\b', caseSensitive: false),
    ),
    (
      make: 'Mazda',
      model: 'CX-50',
      regex: RegExp(r'\bcx[\s-]*50\b', caseSensitive: false),
    ),
    (
      make: 'Mazda',
      model: 'CX-30',
      regex: RegExp(r'\bcx[\s-]*30\b', caseSensitive: false),
    ),
    (
      make: 'Mazda',
      model: 'CX-5',
      regex: RegExp(r'\bcx[\s-]*5\b', caseSensitive: false),
    ),
    (
      make: 'Mazda',
      model: 'MX-5 Miata',
      regex:
          RegExp(r'\b(?:mx[\s-]*5(?:\s+miata)?|miata)\b', caseSensitive: false),
    ),
    (
      make: 'Mazda',
      model: 'Mazda3',
      regex: RegExp(r'\bmazda\s*3\b', caseSensitive: false),
    ),

    // Toyota
    (
      make: 'Toyota',
      model: 'Grand Highlander',
      regex: RegExp(r'\bgrand\s+highlander\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Highlander',
      regex: RegExp(r'\bhighlander\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Corolla Cross',
      regex: RegExp(r'\bcorolla\s+cross\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Corolla',
      regex: RegExp(r'\bcorolla\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'RAV4',
      regex: RegExp(r'\brav[\s-]*4\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: '4Runner',
      regex: RegExp(r'\b4[\s-]*runner\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Land Cruiser',
      regex: RegExp(r'\bland\s+cruiser\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Tacoma',
      regex: RegExp(r'\btacoma\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Tundra',
      regex: RegExp(r'\btundra\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Camry',
      regex: RegExp(r'\bcamry\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Sienna',
      regex: RegExp(r'\bsienna\b', caseSensitive: false),
    ),
    (
      make: 'Toyota',
      model: 'Prius',
      regex: RegExp(r'\bprius\b', caseSensitive: false),
    ),

    // Honda
    (
      make: 'Honda',
      model: 'CR-V',
      regex: RegExp(r'\bcr[\s-]*v\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'HR-V',
      regex: RegExp(r'\bhr[\s-]*v\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Pilot',
      regex: RegExp(r'\bpilot\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Passport',
      regex: RegExp(r'\bpassport\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Prologue',
      regex: RegExp(r'\bprologue\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Odyssey',
      regex: RegExp(r'\bodyssey\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Ridgeline',
      regex: RegExp(r'\bridgeline\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Accord',
      regex: RegExp(r'\baccord\b', caseSensitive: false),
    ),
    (
      make: 'Honda',
      model: 'Civic',
      regex: RegExp(r'\bcivic\b', caseSensitive: false),
    ),

    // Nissan / Kia / Subaru / Dodge / Chrysler
    (
      make: 'Nissan',
      model: 'Pathfinder',
      regex: RegExp(r'\bpathfinder\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Rogue',
      regex: RegExp(r'\brogue\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Murano',
      regex: RegExp(r'\bmurano\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Armada',
      regex: RegExp(r'\barmada\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Frontier',
      regex: RegExp(r'\bfrontier\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Titan',
      regex: RegExp(r'\btitan\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Altima',
      regex: RegExp(r'\baltima\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Sentra',
      regex: RegExp(r'\bsentra\b', caseSensitive: false),
    ),
    (
      make: 'Nissan',
      model: 'Kicks',
      regex: RegExp(r'\bkicks\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'Telluride',
      regex: RegExp(r'\btelluride\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'Sorento',
      regex: RegExp(r'\bsorento\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'Sportage',
      regex: RegExp(r'\bsportage\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'Carnival',
      regex: RegExp(r'\bcarnival\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'K5',
      regex: RegExp(r'\bk5\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'EV9',
      regex: RegExp(r'\bev9\b', caseSensitive: false),
    ),
    (
      make: 'Kia',
      model: 'EV6',
      regex: RegExp(r'\bev6\b', caseSensitive: false),
    ),
    (
      make: 'Subaru',
      model: 'Outback',
      regex: RegExp(r'\boutback\b', caseSensitive: false),
    ),
    (
      make: 'Subaru',
      model: 'Forester',
      regex: RegExp(r'\bforester\b', caseSensitive: false),
    ),
    (
      make: 'Subaru',
      model: 'Crosstrek',
      regex: RegExp(r'\bcrosstrek\b', caseSensitive: false),
    ),
    (
      make: 'Subaru',
      model: 'Ascent',
      regex: RegExp(r'\bascent\b', caseSensitive: false),
    ),
    (
      make: 'Subaru',
      model: 'WRX',
      regex: RegExp(r'\bwrx\b', caseSensitive: false),
    ),
    (
      make: 'Dodge',
      model: 'Durango',
      regex: RegExp(r'\bdurango\b', caseSensitive: false),
    ),
    (
      make: 'Dodge',
      model: 'Charger',
      regex: RegExp(r'\bcharger\b', caseSensitive: false),
    ),
    (
      make: 'Dodge',
      model: 'Challenger',
      regex: RegExp(r'\bchallenger\b', caseSensitive: false),
    ),
    (
      make: 'Dodge',
      model: 'Hornet',
      regex: RegExp(r'\bhornet\b', caseSensitive: false),
    ),
    (
      make: 'Chrysler',
      model: 'Pacifica',
      regex: RegExp(r'\bpacifica\b', caseSensitive: false),
    ),
  ];

  static final List<({String canonical, RegExp regex})> _trimPatterns = [
    (
      canonical: 'King Ranch',
      regex: RegExp(r'\bking\s+ranch\b', caseSensitive: false),
    ),
    (
      canonical: 'Black Label',
      regex: RegExp(r'\bblack\s+label\b', caseSensitive: false),
    ),
    (
      canonical: 'Premiere III',
      regex: RegExp(
        r'\bpremiere?[\s-]+(?:iii|3)\b(?![.\d\w-])',
        caseSensitive: false,
      ),
    ),
    (
      canonical: 'Premiere II',
      regex: RegExp(
        r'\bpremiere?[\s-]+(?:ii|2)\b(?![.\d\w-])',
        caseSensitive: false,
      ),
    ),
    (
      canonical: 'Premiere I',
      regex: RegExp(
        r'\bpremiere?[\s-]+(?:i|1)\b(?![.\d\w-])',
        caseSensitive: false,
      ),
    ),
    (
      canonical: 'Reserve III',
      regex: RegExp(
        r'\breserve[\s-]+(?:iii|3)\b(?![.\d\w-])',
        caseSensitive: false,
      ),
    ),
    (
      canonical: 'Reserve II',
      regex: RegExp(
        r'\breserve[\s-]+(?:ii|2)\b(?![.\d\w-])',
        caseSensitive: false,
      ),
    ),
    (
      canonical: 'Reserve I',
      regex: RegExp(
        r'\breserve[\s-]+(?:i|1)\b(?![.\d\w-])',
        caseSensitive: false,
      ),
    ),
    (
      canonical: 'Big Bend',
      regex: RegExp(r'\bbig\s+bend\b', caseSensitive: false),
    ),
    (
      canonical: 'Outer Banks',
      regex: RegExp(r'\bouter\s+banks\b', caseSensitive: false),
    ),
    (
      canonical: 'Heritage Edition',
      regex: RegExp(r'\bheritage\s+edition\b', caseSensitive: false),
    ),
    (
      canonical: 'Raptor R',
      regex: RegExp(r'\braptor\s+r\b', caseSensitive: false),
    ),
    (
      canonical: 'Dark Horse',
      regex: RegExp(r'\bdark\s+horse\b', caseSensitive: false),
    ),
    (
      canonical: 'GT Premium',
      regex: RegExp(r'\bgt\s+premium\b', caseSensitive: false),
    ),
    (
      canonical: 'EcoBoost Premium',
      regex: RegExp(r'\becoboost\s+premium\b', caseSensitive: false),
    ),
    (
      canonical: 'ST-Line Elite',
      regex: RegExp(r'\bst[\s-]+line\s+elite\b', caseSensitive: false),
    ),
    (
      canonical: 'ST-Line Select',
      regex: RegExp(r'\bst[\s-]+line\s+select\b', caseSensitive: false),
    ),
    (
      canonical: 'ST-Line',
      regex: RegExp(r'\bst[\s-]+line\b', caseSensitive: false),
    ),
    (
      canonical: 'High Country',
      regex: RegExp(r'\bhigh\s+country\b', caseSensitive: false),
    ),
    (
      canonical: 'Custom Trail Boss',
      regex: RegExp(r'\bcustom\s+trail\s+boss\b', caseSensitive: false),
    ),
    (
      canonical: 'LT Trail Boss',
      regex: RegExp(r'\blt\s+trail\s+boss\b', caseSensitive: false),
    ),
    (
      canonical: 'Denali Ultimate',
      regex: RegExp(r'\bdenali\s+ultimate\b', caseSensitive: false),
    ),
    (
      canonical: 'Big Horn',
      regex: RegExp(r'\bbig\s+horn\b', caseSensitive: false),
    ),
    (
      canonical: 'Lone Star',
      regex: RegExp(r'\blone\s+star\b', caseSensitive: false),
    ),
    (
      canonical: 'Rubicon X',
      regex: RegExp(r'\brubicon\s+x\b', caseSensitive: false),
    ),
    (
      canonical: 'Summit Reserve',
      regex: RegExp(r'\bsummit\s+reserve\b', caseSensitive: false),
    ),
    (
      canonical: 'TRD Pro',
      regex: RegExp(r'\btrd\s+pro\b', caseSensitive: false),
    ),
    (
      canonical: 'TRD Off-Road',
      regex: RegExp(r'\btrd\s+off[\s-]*road\b', caseSensitive: false),
    ),
    (
      canonical: 'TRD Sport',
      regex: RegExp(r'\btrd\s+sport\b', caseSensitive: false),
    ),
    (
      canonical: '1794 Edition',
      regex: RegExp(r'\b1794(?:\s+edition)?\b', caseSensitive: false),
    ),
    (
      canonical: 'Carbon Edition',
      regex: RegExp(r'\bcarbon\s+edition\b', caseSensitive: false),
    ),
    (
      canonical: 'Black Edition',
      regex: RegExp(r'\bblack\s+edition\b', caseSensitive: false),
    ),
    (
      canonical: 'TrailSport Elite',
      regex: RegExp(r'\btrail\s*sport\s+elite\b', caseSensitive: false),
    ),
    (
      canonical: 'TrailSport',
      regex: RegExp(r'\btrail\s*sport\b', caseSensitive: false),
    ),
    (
      canonical: 'N Line',
      regex: RegExp(r'\bn[\s-]+line\b', caseSensitive: false),
    ),
    (
      canonical: 'Badlands',
      regex: RegExp(r'\bbadlands\b', caseSensitive: false),
    ),
    (
      canonical: 'Wildtrak',
      regex: RegExp(r'\bwildtrak\b', caseSensitive: false),
    ),
    (
      canonical: 'Everglades',
      regex: RegExp(r'\beverglades\b', caseSensitive: false),
    ),
    (
      canonical: 'Platinum',
      regex: RegExp(r'\bplatinum\b', caseSensitive: false),
    ),
    (
      canonical: 'Lariat',
      regex: RegExp(r'\blariat\b', caseSensitive: false),
    ),
    (
      canonical: 'Tremor',
      regex: RegExp(r'\btremor\b', caseSensitive: false),
    ),
    (
      canonical: 'Raptor',
      regex: RegExp(r'\braptor\b', caseSensitive: false),
    ),
    (canonical: 'XLT', regex: RegExp(r'\bxlt\b', caseSensitive: false)),
    (canonical: 'STX', regex: RegExp(r'\bstx\b', caseSensitive: false)),
    (canonical: 'XL', regex: RegExp(r'\bxl\b', caseSensitive: false)),
    (canonical: 'Reserve', regex: RegExp(r'\breserve\b', caseSensitive: false)),
    (
      canonical: 'Premiere',
      regex: RegExp(r'\bpremiere\b', caseSensitive: false),
    ),
    (
      canonical: 'Premier',
      regex: RegExp(r'\bpremier\b', caseSensitive: false),
    ),
    (
      canonical: 'Titanium',
      regex: RegExp(r'\btitanium\b', caseSensitive: false),
    ),
    (canonical: 'Limited', regex: RegExp(r'\blimited\b', caseSensitive: false)),
    (
      canonical: 'Calligraphy',
      regex: RegExp(r'\bcalligraphy\b', caseSensitive: false),
    ),
    (canonical: 'XRT', regex: RegExp(r'\bxrt\b', caseSensitive: false)),
    (canonical: 'SEL', regex: RegExp(r'\bsel\b', caseSensitive: false)),
    (canonical: 'SE', regex: RegExp(r'\bse\b', caseSensitive: false)),
    (canonical: 'LTZ', regex: RegExp(r'\bltz\b', caseSensitive: false)),
    (canonical: 'RST', regex: RegExp(r'\brst\b', caseSensitive: false)),
    (canonical: 'ZR2', regex: RegExp(r'\bzr2\b', caseSensitive: false)),
    (canonical: 'Z71', regex: RegExp(r'\bz71\b', caseSensitive: false)),
    (canonical: 'AT4X', regex: RegExp(r'\bat4x\b', caseSensitive: false)),
    (canonical: 'AT4', regex: RegExp(r'\bat4\b', caseSensitive: false)),
    (canonical: 'Denali', regex: RegExp(r'\bdenali\b', caseSensitive: false)),
    (canonical: 'SLT', regex: RegExp(r'\bslt\b', caseSensitive: false)),
    (canonical: 'SLE', regex: RegExp(r'\bsle\b', caseSensitive: false)),
    (
      canonical: 'Elevation',
      regex: RegExp(r'\belevation\b', caseSensitive: false),
    ),
    (canonical: 'Laramie', regex: RegExp(r'\blaramie\b', caseSensitive: false)),
    (canonical: 'Rebel', regex: RegExp(r'\brebel\b', caseSensitive: false)),
    (
      canonical: 'Tradesman',
      regex: RegExp(r'\btradesman\b', caseSensitive: false),
    ),
    (canonical: 'TRX', regex: RegExp(r'\btrx\b', caseSensitive: false)),
    (canonical: 'Rubicon', regex: RegExp(r'\brubicon\b', caseSensitive: false)),
    (canonical: 'Sahara', regex: RegExp(r'\bsahara\b', caseSensitive: false)),
    (canonical: 'Willys', regex: RegExp(r'\bwillys\b', caseSensitive: false)),
    (
      canonical: 'Overland',
      regex: RegExp(r'\boverland\b', caseSensitive: false),
    ),
    (canonical: 'Summit', regex: RegExp(r'\bsummit\b', caseSensitive: false)),
    (canonical: 'Touring', regex: RegExp(r'\btouring\b', caseSensitive: false)),
    (canonical: 'Elite', regex: RegExp(r'\belite\b', caseSensitive: false)),
    (
      canonical: 'Preferred',
      regex: RegExp(r'\bpreferred\b', caseSensitive: false),
    ),
    (canonical: 'SR5', regex: RegExp(r'\bsr5\b', caseSensitive: false)),
    (canonical: 'XSE', regex: RegExp(r'\bxse\b', caseSensitive: false)),
    (canonical: 'XLE', regex: RegExp(r'\bxle\b', caseSensitive: false)),
    (canonical: 'EX-L', regex: RegExp(r'\bex-l\b', caseSensitive: false)),
    (canonical: 'RTL', regex: RegExp(r'\brtl\b', caseSensitive: false)),
    (
      canonical: 'PRO-4X',
      regex: RegExp(r'\bpro[\s-]*4x\b', caseSensitive: false),
    ),
    (canonical: 'SV', regex: RegExp(r'\bsv\b', caseSensitive: false)),
    (canonical: 'SL', regex: RegExp(r'\bsl\b', caseSensitive: false)),
    (canonical: 'LT', regex: RegExp(r'\blt\b', caseSensitive: false)),
    (canonical: 'WT', regex: RegExp(r'\bwt\b', caseSensitive: false)),
    (canonical: 'LS', regex: RegExp(r'\bls\b', caseSensitive: false)),
    (canonical: 'GT', regex: RegExp(r'\bgt\b', caseSensitive: false)),
    (canonical: 'ST', regex: RegExp(r'\bst\b', caseSensitive: false)),
  ];

  static const List<String> _specificColors = [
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

  static const List<String> _basicColors = [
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

  static final List<({String label, RegExp regex, RegExp matchRegex})>
      _strictPackageRules = [
    (
      label: 'FX4 Off-Road',
      regex: RegExp(r'\bfx4\b', caseSensitive: false),
      matchRegex: RegExp(r'\bfx4\b', caseSensitive: false),
    ),
    (
      label: '301A Package',
      regex: RegExp(r'\b301a\b', caseSensitive: false),
      matchRegex: RegExp(r'\b301a\b', caseSensitive: false),
    ),
    (
      label: '302A Package',
      regex: RegExp(r'\b302a\b', caseSensitive: false),
      matchRegex: RegExp(r'\b302a\b', caseSensitive: false),
    ),
    (
      label: '303A Package',
      regex: RegExp(r'\b303a\b', caseSensitive: false),
      matchRegex: RegExp(r'\b303a\b', caseSensitive: false),
    ),
    (
      label: '501A Package',
      regex: RegExp(r'\b501a\b', caseSensitive: false),
      matchRegex: RegExp(r'\b501a\b', caseSensitive: false),
    ),
    (
      label: '502A Package',
      regex: RegExp(r'\b502a\b', caseSensitive: false),
      matchRegex: RegExp(r'\b502a\b', caseSensitive: false),
    ),
    (
      label: 'Black Appearance Package',
      regex: RegExp(r'\bblack\s+appearance\b', caseSensitive: false),
      matchRegex: RegExp(r'\bblack\s+appearance\b', caseSensitive: false),
    ),
    (
      label: 'Bed Utility Package',
      regex: RegExp(r'\bbed\s+utility\b', caseSensitive: false),
      matchRegex: RegExp(r'\bbed\s+utility\b', caseSensitive: false),
    ),
    (
      label: 'Max Tow / Tow-Haul',
      regex: RegExp(
        r'\b(?:max\s+(?:trailer\s+)?tow|tow\s*\/\s*haul)\b',
        caseSensitive: false,
      ),
      matchRegex: RegExp(
        r'\b(?:max\s+(?:trailer\s+)?tow|tow\s*\/\s*haul)\b',
        caseSensitive: false,
      ),
    ),
    (
      label: 'Pro Power Onboard',
      regex: RegExp(r'\bpro\s+power\b', caseSensitive: false),
      matchRegex: RegExp(r'\bpro\s+power\b', caseSensitive: false),
    ),
    (
      label: 'BlueCruise',
      regex: RegExp(r'\bblue\s*cruise\b', caseSensitive: false),
      matchRegex: RegExp(r'\bblue\s*cruise\b', caseSensitive: false),
    ),
  ];

  static List<String> splitClauses(String text) {
    if (text.trim().isEmpty) return const [];
    final protected = text.replaceAllMapped(
      RegExp(r'(\d)\.(\d)'),
      (m) => '${m.group(1)}__DEC__${m.group(2)}',
    );
    return protected
        .split(RegExp(r'[.,;\n•|]+'))
        .map((s) => s.replaceAll('__DEC__', '.').trim())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static bool isPreferenceClause(String clause) {
    return RegExp(
      r'\b(?:prefer(?:s|red)?|ideally|nice\s+to\s+have|optional|if\s+possible|bonus)\b',
      caseSensitive: false,
    ).hasMatch(clause);
  }

  static String extractBedLengthFromQuery(String rawText) {
    if (rawText.trim().isEmpty) return '';
    final s = rawText.toLowerCase();

    if (RegExp(
          r"\b(?:6\.75|6\.8|6[\s-]*3\/4)\s*(?:ft\.?|foot|feet|')?(?:\s*(?:pickup\s*)?(?:bed|box))?\b",
          caseSensitive: false,
        ).hasMatch(s) &&
        (RegExp(r"\b(?:bed|box|ft\.?|foot|feet|')\b", caseSensitive: false)
                .hasMatch(s) ||
            s.contains('3/4'))) {
      return "6.75'";
    }

    if (RegExp(
          r"\b(?:6\.5|6[\s-]*1\/2)\s*(?:ft\.?|foot|feet|')(?:\s*(?:pickup\s*)?(?:bed|box))?",
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r'\b(?:6\.5|6[\s-]*1\/2)\s*(?:pickup\s*)?(?:bed|box)\b',
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r'\b(?:bed|box)\s*(?:length\s*(?:of|:)?\s*)?(?:6\.5|6[\s-]*1\/2)\b',
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r'\b157(?:\.\d+)?\s*(?:in\.?|inch(?:es)?|")?\s*(?:wb|wheelbase)\b',
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r'\b78(?:\.9)?\s*(?:in\.?|inch(?:es)?|")\s*(?:bed|box)\b',
          caseSensitive: false,
        ).hasMatch(s)) {
      return "6.5'";
    }

    if (RegExp(
          r"\b(?:5\.5|5\.6|5\.7|5[\s-]*1\/2)\s*(?:ft\.?|foot|feet|')(?:\s*(?:pickup\s*)?(?:bed|box))?",
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(r'''\b5'\s*7"?\s*(?:bed|box)?''', caseSensitive: false)
            .hasMatch(s) ||
        RegExp(
          r'\b(?:5\.5|5[\s-]*1\/2)\s*(?:pickup\s*)?(?:bed|box)\b',
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r'\b(?:bed|box)\s*(?:length\s*(?:of|:)?\s*)?(?:5\.5|5[\s-]*1\/2)\b',
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(r'\bshort\s+(?:pickup\s+)?(?:bed|box)\b', caseSensitive: false)
            .hasMatch(s)) {
      return "5.5'";
    }

    if (RegExp(
          r"\b8(?:\.0)?\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r'\b8(?:\.0)?\s*(?:pickup\s*)?(?:bed|box)\b',
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(
          r"\b(?:bed|box)\s*(?:length\s*(?:of|:)?\s*)?8(?:\.0)?\s*(?:ft\.?|foot|feet|')?\b",
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(r'\blong\s+(?:pickup\s+)?(?:bed|box)\b', caseSensitive: false)
            .hasMatch(s) ||
        RegExp(
          r'\b9[678](?:\.\d+)?\s*(?:in\.?|inch(?:es)?|")\s*(?:bed|box)\b',
          caseSensitive: false,
        ).hasMatch(s)) {
      return "8'";
    }

    if (RegExp(
          r"\b5(?:\.0)?\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(r'\b5(?:\.0)?[\s-]*(?:ft|foot)\s*(?:bed|box)\b',
                caseSensitive: false)
            .hasMatch(s)) {
      return "5'";
    }

    if (RegExp(
          r"\b6(?:\.0)?\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(s) ||
        RegExp(r'\b6(?:\.0)?[\s-]*(?:ft|foot)\s*(?:bed|box)\b',
                caseSensitive: false)
            .hasMatch(s)) {
      return "6'";
    }

    return '';
  }

  static List<String> bedLengthToCosmosFacetValues(String bedLength) {
    final clean = bedLength.trim().replaceAll(RegExp(r"'$"), '');
    switch (clean) {
      case '5':
        return const ['5-ft bed'];
      case '5.5':
        return const ["5-1/2' Box", '5.5-Ft.'];
      case '6':
        return const ['6-ft bed'];
      case '6.5':
        return const ["6-1/2' Box"];
      case '6.75':
        return const ["6 3/4' Box"];
      case '8':
        return const ["8' Box"];
      default:
        return const [];
    }
  }

  static String formatBedLengthLabel(String bedLength) {
    if (bedLength.trim().isEmpty) return '';
    final clean = bedLength.trim().replaceAll(RegExp(r"'$"), '');
    return '$clean ft Bed';
  }

  static String extractBedLengthFromVehicle(
    Map<String, dynamic> v, {
    String fullCommentsClean = '',
    String facetBedLength = '',
  }) {
    if (facetBedLength.isNotEmpty) return facetBedLength;

    final existing = (v['bedLength']?.toString() ?? '').trim();
    if (existing.isNotEmpty) return existing;

    final title = (v['VehicleName'] ?? v['title'] ?? '').toString();
    final body =
        '${v['VehicleBodyStyle'] ?? v['bodyStyle'] ?? ''} ${v['VehicleBodyType'] ?? ''}';
    final rawHl = (v['VehicleHighlightsModel'] is Map)
        ? ((v['VehicleHighlightsModel'] as Map)['Highlights'] as List?)
        : (v['highlights'] as List?);
    final highlights =
        rawHl?.map((e) => e.toString()).join(' | ') ?? '';
    final text = '$title | $body | $highlights | $fullCommentsClean';

    if (RegExp(
          r"\b(?:6\.75|6[\s-]*3\/4)\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(text) ||
        RegExp(r"\b6\s+3\/4'\s*box\b", caseSensitive: false).hasMatch(text)) {
      return "6.75'";
    }

    if (RegExp(
          r"\b(?:6\.5|6[\s-]*1\/2)\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:styleside\s+|pickup\s+)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(text) ||
        RegExp(r"\b6-1\/2'\s*box\b", caseSensitive: false).hasMatch(text)) {
      return "6.5'";
    }

    if (RegExp(
          r"\b(?:5\.5|5[\s-]*1\/2)\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:styleside\s+|pickup\s+)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(text) ||
        RegExp(r'''\b5'\s*7"?\s*(?:pickup\s*)?(?:bed|box)\b''',
                caseSensitive: false)
            .hasMatch(text) ||
        RegExp(r"\b5-1\/2'\s*box\b", caseSensitive: false).hasMatch(text)) {
      return "5.5'";
    }

    if (RegExp(
          r"\b8(?:\.0)?\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:styleside\s+|pickup\s+)?(?:bed|box)\b",
          caseSensitive: false,
        ).hasMatch(text) ||
        RegExp(r"\b8'\s*box\b", caseSensitive: false).hasMatch(text)) {
      return "8'";
    }

    if (RegExp(
      r"\b5(?:\.0)?\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b",
      caseSensitive: false,
    ).hasMatch(text)) {
      return "5'";
    }

    if (RegExp(
      r"\b6(?:\.0)?\s*(?:-|\s)*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)\b",
      caseSensitive: false,
    ).hasMatch(text)) {
      return "6'";
    }

    final modelStr =
        '${v['VehicleModel'] ?? v['model'] ?? ''} $title'.toLowerCase();
    final isF150 = RegExp(r'\bf[\s+-]*150\b').hasMatch(modelStr) &&
        !modelStr.contains('lightning');
    final cab = extractCabStyleFromText('$body $title $fullCommentsClean');

    if (isF150) {
      if (RegExp(
        r'\b157(?:\.\d+)?[\s-]*(?:in\.?|inch(?:es)?|")\s*(?:wb|wheelbase)\b',
        caseSensitive: false,
      ).hasMatch(text)) {
        return "6.5'";
      }
      if (cab == 'Crew Cab' &&
          RegExp(
            r'\b145(?:\.\d+)?[\s-]*(?:in\.?|inch(?:es)?|")\s*(?:wb|wheelbase)\b',
            caseSensitive: false,
          ).hasMatch(text)) {
        return "5.5'";
      }

      final rawLen = v['Length'] ?? v['vehicleLength'];
      final lenNum = rawLen is num
          ? rawLen.toDouble()
          : (double.tryParse(rawLen?.toString() ?? '') ?? 0.0);
      if (lenNum > 0) {
        if (cab == 'Regular Cab') {
          if (lenNum >= 207 && lenNum <= 212) return "6.5'";
          if (lenNum >= 225 && lenNum <= 230) return "8'";
        } else if (cab == 'SuperCab') {
          if (lenNum >= 229 && lenNum <= 235) return "6.5'";
          if (lenNum >= 248 && lenNum <= 253) return "8'";
        }
      }
    }

    return '';
  }

  static String extractCabStyleFromText(String rawText) {
    if (rawText.trim().isEmpty) return '';
    if (RegExp(
      r'\b(?:super\s*crew|crew\s*cab|crewcab|crewmax|megacab|mega\s+cab)\b',
      caseSensitive: false,
    ).hasMatch(rawText)) {
      return 'Crew Cab';
    }
    if (RegExp(
      r'\b(?:super\s*cab|extended\s*cab|ext\.?\s*cab|double\s*cab|quad\s*cab|king\s*cab|\bx[12][a-z]\b)\b',
      caseSensitive: false,
    ).hasMatch(rawText)) {
      return 'SuperCab';
    }
    if (RegExp(
      r'\b(?:regular\s*cab|reg\.?\s*cab|single\s*cab|standard\s*cab)\b',
      caseSensitive: false,
    ).hasMatch(rawText)) {
      return 'Regular Cab';
    }
    return '';
  }

  static String normalizeDoorsInput(Object? rawDoors) {
    if (rawDoors == null) return '';
    final s = rawDoors.toString().trim();
    if (s.isEmpty) return '';
    final lower = s.toLowerCase();
    if (lower == 'any' ||
        lower == 'any doors' ||
        lower == 'all' ||
        lower == '0') {
      return '';
    }
    final digitMatch = RegExp(r'\b([2345])\b').firstMatch(lower);
    if (digitMatch != null) return digitMatch.group(1)!;
    final prefixDigit =
        RegExp(r'^([2345])(?:[-\s]*(?:doors?|dr\.?))?$').firstMatch(lower);
    if (prefixDigit != null) return prefixDigit.group(1)!;
    if (RegExp(r'\btwo\b').hasMatch(lower)) return '2';
    if (RegExp(r'\bthree\b').hasMatch(lower)) return '3';
    if (RegExp(r'\bfour\b').hasMatch(lower)) return '4';
    if (RegExp(r'\bfive\b').hasMatch(lower)) return '5';
    return '';
  }

  static String extractDoorsFromQuery(String rawText) {
    if (rawText.trim().isEmpty) return '';
    final scrubbed = rawText.replaceAll(
      RegExp(
        r'\b\d[-\s]*door\s+intelligent\s+access\b|\b(?:garage|barn|roll[\s-]*up|rear|cargo)\s+doors?\b',
        caseSensitive: false,
      ),
      ' ',
    );
    final numMatch = RegExp(
      r'\b([2345])[-\s]*(?:doors?|dr\.?)\b',
      caseSensitive: false,
    ).firstMatch(scrubbed);
    if (numMatch != null) return numMatch.group(1)!;
    if (RegExp(r'\btwo[-\s]*doors?\b', caseSensitive: false).hasMatch(scrubbed)) {
      return '2';
    }
    if (RegExp(r'\bthree[-\s]*doors?\b', caseSensitive: false)
        .hasMatch(scrubbed)) {
      return '3';
    }
    if (RegExp(r'\bfour[-\s]*doors?\b', caseSensitive: false)
        .hasMatch(scrubbed)) {
      return '4';
    }
    if (RegExp(r'\bfive[-\s]*doors?\b', caseSensitive: false)
        .hasMatch(scrubbed)) {
      return '5';
    }
    return '';
  }

  static String formatDoorsLabel(String doors) {
    final clean = normalizeDoorsInput(doors);
    if (clean.isEmpty) return '';
    return '$clean Doors';
  }

  static String extractDoorsFromVehicle(
    Map<String, dynamic> v, {
    String fullCommentsClean = '',
  }) {
    final explicit = normalizeDoorsInput(
      v['doors'] ?? v['Doors'] ?? v['VehicleDoors'],
    );
    if (explicit.isNotEmpty) return explicit;

    final vin =
        (v['VehicleVin'] ?? v['vin'] ?? '').toString().trim().toUpperCase();
    final modelCode = (v['VehicleModelCode'] ?? v['modelCode'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    final title = (v['VehicleName'] ?? v['title'] ?? '').toString().trim();
    final model = (v['VehicleModel'] ?? v['model'] ?? '').toString().trim();
    final trim = (v['VehicleTrim'] ?? v['trim'] ?? '').toString().trim();
    final bodyStyle =
        (v['VehicleBodyStyle'] ?? v['bodyStyle'] ?? '').toString().trim();
    final bodyType =
        (v['VehicleBodyType'] ?? v['bodyType'] ?? '').toString().trim();
    final bodyCombined = '$bodyStyle $bodyType $title $trim';

    // 1. Explicit door count in bodyStyle / bodyType / title / trim (e.g. "Sedan 4 Dr.", "4dr Car", "2-Door")
    final explicitBodyMatch = RegExp(
      r'\b([2345])[-\s]*(?:doors?|dr\.?)\b',
      caseSensitive: false,
    ).firstMatch(bodyCombined);
    if (explicitBodyMatch != null) {
      return explicitBodyMatch.group(1)!;
    }

    final modelTitleLower = '$model $title'.toLowerCase();
    final rawLen = v['Length'] ?? v['vehicleLength'];
    final lenNum = rawLen is num
        ? rawLen.toDouble()
        : (double.tryParse(rawLen?.toString() ?? '') ?? 0.0);

    // 2. Full-size Ford Bronco (2-Door vs 4-Door; excludes Bronco Sport which is always 4-Door)
    final isFullSizeBronco = RegExp(r'\bbronco\b').hasMatch(modelTitleLower) &&
        !RegExp(r'\bbronco\s+sport\b').hasMatch(modelTitleLower);
    if (isFullSizeBronco) {
      final code = modelCode.isNotEmpty
          ? modelCode
          : (vin.length >= 7 && vin.startsWith('1FM')
              ? vin.substring(4, 7)
              : '');
      if (RegExp(r'^E\d[AC]$').hasMatch(code)) return '2';
      if (RegExp(r'^E\d[BDEJ]$').hasMatch(code)) return '4';
      if (lenNum >= 165 && lenNum < 181) return '2';
      if (lenNum >= 184) return '4';
    }

    // 3. Jeep Wrangler (2-Door vs 4-Door Unlimited / 4xe)
    if (RegExp(r'\bwrangler\b').hasMatch(modelTitleLower)) {
      if (RegExp(
        r'\b(?:unlimited|4xe|rubicon\s+392)\b',
        caseSensitive: false,
      ).hasMatch('$title $trim $fullCommentsClean')) {
        return '4';
      }
      if (lenNum >= 183) return '4';
      if (lenNum >= 155 && lenNum < 176) return '2';
    }

    // 4. Scrubbed build-sheet comments check (ignoring Ford "2-door Intelligent Access" keyless entry!)
    if (fullCommentsClean.isNotEmpty) {
      final scrubbedComments = fullCommentsClean.replaceAll(
        RegExp(
          r'\b\d[-\s]*door\s+intelligent\s+access\b|\b(?:garage|barn|roll[\s-]*up|rear|cargo|sliding)\s+doors?\b',
          caseSensitive: false,
        ),
        ' ',
      );
      final commentDoorMatch = RegExp(
        r'\b([2345])[-\s]*(?:doors?|dr\.?)\b',
        caseSensitive: false,
      ).firstMatch(scrubbedComments);
      if (commentDoorMatch != null) {
        return commentDoorMatch.group(1)!;
      }
    }

    // 5. Pickup Trucks: Regular Cab = 2 Doors; SuperCab / Extended Cab / Crew Cab / SuperCrew = 4 Doors
    final existingCab = (v['cabStyle']?.toString() ?? '').trim();
    final cab = existingCab.isNotEmpty
        ? existingCab
        : extractCabStyleFromText('$bodyStyle $bodyType $title $fullCommentsClean');
    if (cab == 'Regular Cab' || RegExp(r'^1FT[MN]F1').hasMatch(vin)) {
      return '2';
    }
    if (cab == 'Crew Cab' || cab == 'SuperCab') {
      return '4';
    }
    if (RegExp(
      r'\b(?:maverick|f[\s-]*150\s+lightning|gladiator|ridgeline|santa\s+cruz)\b',
    ).hasMatch(modelTitleLower)) {
      return '4';
    }

    // 6. 2-Door Coupes, Convertibles, and Sports Cars
    if (RegExp(
          r'\b(?:coupe|convertible|roadster|spyder|targa)\b',
          caseSensitive: false,
        ).hasMatch(bodyCombined) &&
        !RegExp(
          r'\b(?:gran\s+coupe|4[-\s]*door\s+coupe|sportback)\b',
          caseSensitive: false,
        ).hasMatch(bodyCombined)) {
      return '2';
    }
    if ((RegExp(r'\bmustang\b').hasMatch(modelTitleLower) &&
            !RegExp(r'\bmach[\s-]*e\b').hasMatch(modelTitleLower)) ||
        RegExp(
          r'\b(?:corvette|camaro|challenger|miata|mx[\s-]*5|brz|gr86|supra|370z|nissan\s+z)\b',
        ).hasMatch(modelTitleLower)) {
      return '2';
    }

    // 7. Hyundai Veloster 3-Door
    if (RegExp(r'\bveloster\b').hasMatch(modelTitleLower)) {
      return '3';
    }

    // 8. Standard 4-Door Sedans, SUVs, Crossovers, Wagons, Hatchbacks, and Minivans
    if (RegExp(
          r'\b(?:sedan|sport\s+utility|suv|utility|wagon|minivan|passenger\s+van|hatchback|crossover)\b',
          caseSensitive: false,
        ).hasMatch('$bodyStyle $bodyType') &&
        !isFullSizeBronco &&
        !RegExp(r'\bwrangler\b').hasMatch(modelTitleLower)) {
      return '4';
    }

    if (RegExp(
      r'\b(?:bronco\s+sport|mach[\s-]*e|explorer|escape|edge|expedition|ecosport|fusion|taurus|nautilus|aviator|corsair|navigator|mkz|mkc|mkx|elantra|sonata|tucson|santa\s+fe|palisade|kona|venue|ioniq|cx[\s-]*\d+|mazda\s*3|mazda\s*6|rogue|murano|pathfinder|armada|kicks|altima|sentra|versa|equinox|traverse|tahoe|suburban|trax|trailblazer|blazer|malibu|compass|cherokee|grand\s+cherokee|wagoneer|durango|pacifica|hornet|telluride|sorento|sportage|carnival|k5|ev6|ev9|outback|forester|crosstrek|ascent|wrx|rav4|highlander|4runner|camry|corolla|sienna|prius|cr[\s-]*v|hr[\s-]*v|pilot|passport|odyssey|accord|civic)\b',
    ).hasMatch(modelTitleLower)) {
      return '4';
    }

    return '';
  }

  static String extractEngineSpecFromText(String rawText) {
    if (rawText.trim().isEmpty) return '';
    final dispMatch = RegExp(
      r'\b(2\.0|2\.3|2\.5|2\.7|3\.0|3\.3|3\.5|3\.6|5\.0|5\.3|5\.7|6\.2|6\.4|6\.6|6\.7|6\.8|7\.3)\s*l?\b',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (dispMatch != null &&
        RegExp(
          r'\b(?:\d\.\d\s*l|v[68]|ecoboost|powerboost|power\s*stroke|diesel|engine|hemi|godzilla|duramax|cummins)\b',
          caseSensitive: false,
        ).hasMatch(rawText)) {
      return '${dispMatch.group(1)}L';
    }
    if (RegExp(r'\b(?:power\s*boost|full\s+hybrid|\bhybrid\b)\b',
            caseSensitive: false)
        .hasMatch(rawText)) {
      return 'Hybrid';
    }
    if (RegExp(r'\b(?:diesel|power\s*stroke|duramax|cummins)\b',
            caseSensitive: false)
        .hasMatch(rawText)) {
      return 'Diesel';
    }
    if (RegExp(r'\b(?:plug[\s-]*in\s+hybrid|\bphev\b)\b', caseSensitive: false)
        .hasMatch(rawText)) {
      return 'PHEV';
    }
    if (RegExp(r'\becoboost\b', caseSensitive: false).hasMatch(rawText)) {
      return 'EcoBoost';
    }
    if (RegExp(r'\bv8\b|\b8[\s-]*cyl(?:inder)?\b', caseSensitive: false)
        .hasMatch(rawText)) {
      return 'V8';
    }
    if (RegExp(r'\bv6\b|\b6[\s-]*cyl(?:inder)?\b', caseSensitive: false)
        .hasMatch(rawText)) {
      return 'V6';
    }
    return '';
  }

  static List<String> parseExteriorColors(Object? rawColors) {
    final rawItems = rawColors is List
        ? rawColors.map((c) => c?.toString() ?? '').toList()
        : <String>[rawColors?.toString() ?? ''];

    final seen = <String>{};
    final result = <String>[];

    for (final rawItem in rawItems) {
      final parts = rawItem
          .split(RegExp(r'[,;|/]+|\b(?:or|and)\b', caseSensitive: false))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);

      for (final p in parts) {
        final lower = p.toLowerCase();
        if (lower == 'any' || lower == 'any color' || lower == 'all') continue;
        final canonical = lower == 'grey'
            ? 'Gray'
            : p
                .split(RegExp(r'\s+'))
                .where((w) => w.isNotEmpty)
                .map(
                  (w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}',
                )
                .join(' ');
        final key = canonical.toLowerCase();
        if (seen.add(key)) {
          result.add(canonical);
        }
      }
    }

    return result;
  }

  static String _extractColorFromStrictNotes(String strictText) {
    if (strictText.trim().isEmpty) return '';
    var cleaned = strictText.toLowerCase().replaceAll(
          RegExp(
            r'\b(?:black\s+appearance|black\s+label|black\s+edition|black\s+widow|black\s+diamond|blue\s*cruise|blue\s+advantage|gold\s+certified|silver\s+certified|red\s+carpet|green\s+vehicle|dark\s+horse|dark\s+slate|medium\s+dark\s+slate|black\s+interior|gray\s+interior|tan\s+interior)\b',
            caseSensitive: false,
          ),
          ' ',
        );

    final found = <String>[];
    final seenLower = <String>{};

    for (final sc in _specificColors) {
      if (cleaned.contains(sc)) {
        final formatted = sc
            .split(' ')
            .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
            .join(' ');
        if (seenLower.add(formatted.toLowerCase())) {
          found.add(formatted);
        }
        cleaned = cleaned.replaceAll(sc, ' ');
      }
    }
    for (final bc in _basicColors) {
      if (RegExp('\\b$bc\\b', caseSensitive: false).hasMatch(cleaned)) {
        final normalized =
            bc == 'grey' ? 'Gray' : '${bc[0].toUpperCase()}${bc.substring(1)}';
        if (seenLower.add(normalized.toLowerCase())) {
          found.add(normalized);
        }
      }
    }
    return found.join(', ');
  }

  static String _canonicalizeKnownMake(String rawMake) {
    final s = rawMake.trim();
    if (s.isEmpty) return '';
    final lower = s.toLowerCase();
    for (final entry in knownMakes.entries) {
      if (entry.key.toLowerCase() == lower || entry.value.contains(lower)) {
        return entry.key;
      }
    }
    return '';
  }

  static double? _parseSafeDouble(Object? raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    final cleaned = raw.toString().replaceAll(RegExp(r'[^0-9.\-]'), '').trim();
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  static int? _parseSafeInt(Object? raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    final cleaned = raw.toString().replaceAll(RegExp(r'[^0-9\-]'), '').trim();
    if (cleaned.isEmpty) return null;
    return int.tryParse(cleaned) ?? _parseSafeDouble(raw)?.round();
  }

  static ({String make, String model}) normalizeModelInput(
    String rawMake,
    String rawModel,
  ) {
    final cleanMake = rawMake.trim();
    final cleanModel = rawModel.trim();
    final exactMake = _canonicalizeKnownMake(cleanMake);

    if (cleanModel.isEmpty) {
      if (exactMake.isNotEmpty) return (make: exactMake, model: '');
      if (cleanMake.isNotEmpty) {
        for (final entry in _modelPatterns) {
          if (entry.regex.hasMatch(cleanMake)) {
            return (make: entry.make, model: entry.model);
          }
        }
      }
      return (make: cleanMake, model: '');
    }

    for (final entry in _modelPatterns) {
      if (entry.regex.hasMatch(cleanModel)) {
        return (
          make: exactMake.isNotEmpty
              ? exactMake
              : (entry.make.isNotEmpty ? entry.make : cleanMake),
          model: entry.model,
        );
      }
    }
    return (
      make: exactMake.isNotEmpty ? exactMake : cleanMake,
      model: cleanModel,
    );
  }

  static const List<({String value, String label})> lincolnTrimOptions = [
    (value: 'Premiere', label: 'Premiere (All)'),
    (value: 'Premiere I', label: 'Premiere I (1)'),
    (value: 'Premiere II', label: 'Premiere II (2)'),
    (value: 'Premiere III', label: 'Premiere III (3)'),
    (value: 'Reserve', label: 'Reserve (All)'),
    (value: 'Reserve I', label: 'Reserve I (1)'),
    (value: 'Reserve II', label: 'Reserve II (2)'),
    (value: 'Reserve III', label: 'Reserve III (3)'),
    (value: 'Black Label', label: 'Black Label'),
  ];

  static final RegExp _lincolnModelRegex = RegExp(
    r'\b(?:navigator(?:\s+l)?|aviator|nautilus|corsair|continental|mkz|mkx|mkc|mkt|mks|zephyr|town\s+car)\b',
    caseSensitive: false,
  );

  static int? _normalizeLincolnLevelToken(String? rawLevel) {
    if (rawLevel == null || rawLevel.trim().isEmpty) return null;
    final s = rawLevel.trim().toUpperCase();
    if (s == '1' || s == 'I') return 1;
    if (s == '2' || s == 'II') return 2;
    if (s == '3' || s == 'III') return 3;
    return null;
  }

  static String _levelToRoman(int? level) {
    if (level == 1) return 'I';
    if (level == 2) return 'II';
    if (level == 3) return 'III';
    return '';
  }

  static bool isLincolnContext({
    String make = '',
    String model = '',
    String title = '',
    String trim = '',
  }) {
    final mk = make.trim().toLowerCase();
    if (mk == 'lincoln') return true;
    if (mk.isNotEmpty && mk != 'lincoln') return false;
    final combined = '$model $title'.trim();
    if (RegExp(r'\blincoln\b', caseSensitive: false).hasMatch(combined) ||
        _lincolnModelRegex.hasMatch(combined)) {
      return true;
    }
    final tr = trim.trim();
    if (RegExp(
      r'\b(?:premiere(?:\s+(?:iii|ii|i|[123]))?|premier\s+(?:iii|ii|i|[123])|reserve\s+(?:iii|ii|i|[123])|black\s+label)\b',
      caseSensitive: false,
    ).hasMatch(tr)) {
      return true;
    }
    return false;
  }

  static ({String family, int? level, String canonical})?
      parseLincolnTrimDescriptor(
    String rawTrim, {
    bool isLincoln = false,
    bool? lincolnContext,
    bool exactOnly = false,
  }) {
    final effectiveIsLincoln = lincolnContext ?? isLincoln;
    final cleaned = rawTrim
        .replaceAll(RegExp(r'[®™]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return null;

    if (!effectiveIsLincoln &&
        RegExp(r'\bsummit\s+reserve\b', caseSensitive: false)
            .hasMatch(cleaned)) {
      return null;
    }

    if (exactOnly) {
      if (RegExp(r'^(?:lincoln\s+)?black\s+label$', caseSensitive: false)
          .hasMatch(cleaned)) {
        return (family: 'Black Label', level: null, canonical: 'Black Label');
      }
      final premExact = RegExp(
        r'^(?:lincoln\s+)?(premiere|premier)(?:[\s-]+(iii|ii|i|3|2|1))?$',
        caseSensitive: false,
      ).firstMatch(cleaned);
      if (premExact != null) {
        final spelledWithE = premExact.group(1)!.toLowerCase() == 'premiere';
        final lvl = _normalizeLincolnLevelToken(premExact.group(2));
        if (lvl != null || spelledWithE || effectiveIsLincoln) {
          final canonical =
              lvl != null ? 'Premiere ${_levelToRoman(lvl)}' : 'Premiere';
          return (family: 'Premiere', level: lvl, canonical: canonical);
        }
        return null;
      }
      final resExact = RegExp(
        r'^(?:lincoln\s+)?reserve(?:[\s-]+(iii|ii|i|3|2|1))?$',
        caseSensitive: false,
      ).firstMatch(cleaned);
      if (resExact != null) {
        final lvl = _normalizeLincolnLevelToken(resExact.group(1));
        final canonical =
            lvl != null ? 'Reserve ${_levelToRoman(lvl)}' : 'Reserve';
        return (family: 'Reserve', level: lvl, canonical: canonical);
      }
      return null;
    }

    if (RegExp(r'\bblack\s+label\b', caseSensitive: false).hasMatch(cleaned)) {
      return (family: 'Black Label', level: null, canonical: 'Black Label');
    }

    final premGranular = RegExp(
      r'\bpremiere?[\s-]+(iii|ii|i|[123])\b(?![.\d\w-])',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (premGranular != null) {
      final lvl = _normalizeLincolnLevelToken(premGranular.group(1));
      if (lvl != null) {
        return (
          family: 'Premiere',
          level: lvl,
          canonical: 'Premiere ${_levelToRoman(lvl)}',
        );
      }
    }

    final resGranular = RegExp(
      r'\breserve[\s-]+(iii|ii|i|[123])\b(?![.\d\w-])',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (resGranular != null) {
      final lvl = _normalizeLincolnLevelToken(resGranular.group(1));
      if (lvl != null) {
        return (
          family: 'Reserve',
          level: lvl,
          canonical: 'Reserve ${_levelToRoman(lvl)}',
        );
      }
    }

    if (RegExp(r'\bpremiere\b', caseSensitive: false).hasMatch(cleaned) ||
        (effectiveIsLincoln &&
            RegExp(r'\bpremier\b', caseSensitive: false).hasMatch(cleaned))) {
      return (family: 'Premiere', level: null, canonical: 'Premiere');
    }

    if (RegExp(r'\breserve\b', caseSensitive: false).hasMatch(cleaned)) {
      return (family: 'Reserve', level: null, canonical: 'Reserve');
    }

    return null;
  }

  static String mapLincolnEquipmentGroupToGranularTrim(
    String rawCode, {
    String model = '',
    int? year,
  }) {
    final code = rawCode.trim().toUpperCase();
    if (code.isEmpty) return '';
    if (code == '800A' || code == '801A') return 'Black Label';

    final mLower = model.toLowerCase();
    final yr = (year != null && year > 0) ? year : null;

    if (mLower.contains('nautilus')) {
      if (yr == null || yr >= 2024) {
        if (code == '100A' || code == '101A') return 'Premiere I';
        if (code == '102A') return 'Premiere II';
        if (code == '103A') return 'Premiere III';
        if (code == '200A' || code == '201A') return 'Reserve I';
        if (code == '202A') return 'Reserve II';
        if (code == '203A') return 'Reserve III';
      } else {
        if (code == '100A') return 'Premiere I';
        if (code == '101A') return 'Premiere II';
        if (code == '102A') return 'Premiere III';
        if (code == '200A') return 'Reserve I';
        if (code == '201A') return 'Reserve II';
        if (code == '202A') return 'Reserve III';
      }
    } else if (mLower.contains('aviator')) {
      if (code == '100A') return 'Premiere I';
      if (code == '101A') return 'Premiere II';
      if (code == '102A') return 'Premiere III';
      if (yr != null && yr <= 2021) {
        if (code == '200A' || code == '201A' || code == '208A') {
          return 'Reserve I';
        }
        if (code == '202A') return 'Reserve II';
      } else {
        if (code == '200A') return 'Reserve I';
        if (code == '201A') return 'Reserve II';
        if (code == '202A' || code == '203A') return 'Reserve III';
      }
    } else if (mLower.contains('corsair')) {
      if (code == '100A') return 'Premiere I';
      if (code == '101A') return 'Premiere II';
      if (code == '102A') return 'Premiere III';
      if (code == '200A') return 'Reserve I';
      if (code == '201A') return 'Reserve II';
      if (code == '202A' || code == '203A') return 'Reserve III';
    } else if (mLower.contains('navigator')) {
      if (code == '100A') return 'Premiere I';
      if (yr != null && yr <= 2024) {
        if (code == '200A') return 'Reserve I';
        if (code == '201A') return 'Reserve II';
        if (code == '202A') return 'Reserve III';
      } else {
        if (code == '200A' || code == '201A') return 'Reserve I';
        if (code == '202A') return 'Reserve II';
        if (code == '203A') return 'Reserve III';
      }
    } else {
      if (code == '100A') return 'Premiere I';
      if (code == '101A') return 'Premiere II';
      if (code == '102A' || code == '103A') return 'Premiere III';
      if (code == '200A') return 'Reserve I';
      if (code == '201A' || code == '202A') return 'Reserve II';
      if (code == '203A') return 'Reserve III';
    }

    return '';
  }

  static List<String> extractLincolnVdpPackageLabelsFromHtml(String rawHtml) {
    if (rawHtml.trim().isEmpty) return const [];
    final body = rawHtml
        .replaceAll(
          RegExp(r'<style[\s\S]*?</style>', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
          ' ',
        );

    final optMatch = RegExp(
      r'''id=["']Options["'][^>]*>([\s\S]{0,6000})''',
      caseSensitive: false,
    ).firstMatch(body);
    final scopes = optMatch != null ? [optMatch.group(1)!, body] : [body];
    final tagRegex = RegExp(
      r'''<(?:strong|h4)[^>]*>([\s\S]*?)</(?:strong|h4)>|class=["'][^"']*(?:vc_build_package_name|package-info__name)[^"']*["'][^>]*>([\s\S]*?)</''',
      caseSensitive: false,
    );
    final filterRegex = RegExp(
      r'(?:premiere?|reserve)\s*(?:i{1,3}|[123])\b|equipment\s+group\s*\d{3}a|\b[128]0[01238]a\b|black\s+label',
      caseSensitive: false,
    );

    final seen = <String>{};
    final out = <String>[];
    for (final scope in scopes) {
      for (final m in tagRegex.allMatches(scope)) {
        final rawText = (m.group(1) ?? m.group(2) ?? '')
            .replaceAll(RegExp(r'<[^>]+>'), ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (rawText.isNotEmpty &&
            rawText.length <= 100 &&
            filterRegex.hasMatch(rawText) &&
            seen.add(rawText)) {
          out.add(rawText);
        }
      }
      if (out.isNotEmpty && optMatch != null && identical(scope, scopes.first)) {
        break;
      }
    }
    return out;
  }

  static String extractLincolnGranularTrim(
    Map<String, dynamic> vehicle, {
    List<String> vdpLabels = const [],
    String fullCommentsClean = '',
  }) {
    final make =
        (vehicle['make'] ?? vehicle['VehicleMake'] ?? '').toString().trim();
    final model =
        (vehicle['model'] ?? vehicle['VehicleModel'] ?? '').toString().trim();
    final title =
        (vehicle['title'] ?? vehicle['VehicleName'] ?? '').toString().trim();
    final rawTrim = (vehicle['trim'] ??
            vehicle['VehicleTrim'] ??
            vehicle['VehicleRuleAdjustedTrim'] ??
            '')
        .toString()
        .trim();

    final yrDirect = _parseSafeInt(vehicle['year'] ?? vehicle['VehicleYear']);
    final yrFromTitle = RegExp(r'\b(20[12]\d)\b').firstMatch(title)?.group(1);
    final inferredYear =
        (yrDirect != null && yrDirect > 0) ? yrDirect : int.tryParse(yrFromTitle ?? '');

    if (!isLincolnContext(
      make: make,
      model: model,
      title: title,
      trim: rawTrim,
    )) {
      return '';
    }

    final effectiveModel = model.isNotEmpty
        ? model
        : (_lincolnModelRegex.firstMatch(title)?.group(0) ?? '');

    // 1. Structured trim, title, and VDP package header labels
    for (final src in <String>[rawTrim, title, ...vdpLabels]) {
      final desc = parseLincolnTrimDescriptor(src, isLincoln: true);
      if (desc != null && (desc.level != null || desc.family == 'Black Label')) {
        return desc.canonical;
      }
    }

    // 2. Highlights & full dealer comments / option text
    final rawHl = vehicle['highlights'] ??
        vehicle['allHighlights'] ??
        vehicle['matchedFeatures'] ??
        (vehicle['VehicleHighlightsModel'] is Map
            ? (vehicle['VehicleHighlightsModel'] as Map)['Highlights']
            : null);
    final hlList = (rawHl is List)
        ? rawHl.map((e) => e.toString()).toList()
        : const <String>[];

    final comments = <String>[
      ...vdpLabels,
      ...hlList,
      if (fullCommentsClean.isNotEmpty) fullCommentsClean,
      (vehicle['fullCommentsSearchText']?.toString() ?? ''),
      (vehicle['commentsSummary']?.toString() ?? ''),
      (vehicle['agentSummary']?.toString() ?? ''),
    ].where((s) => s.trim().isNotEmpty).join(' | ');

    if (comments.isNotEmpty) {
      if (RegExp(
        r'\bblack\s+label\b|\bequipment\s+group\s*80[01]a\b',
        caseSensitive: false,
      ).hasMatch(comments)) {
        return 'Black Label';
      }

      // Case-sensitive uppercase Roman numerals (I, II, III) in free-form comments avoid matching pronoun "I"
      final romanMatch = RegExp(
        r'\b([Pp]remiere?|[Rr]eserve)\s+(III|II|I)\b(?![-\w])',
      ).firstMatch(comments);
      if (romanMatch != null) {
        final fam = romanMatch.group(1)!.toLowerCase().startsWith('p')
            ? 'Premiere'
            : 'Reserve';
        final lvl = _normalizeLincolnLevelToken(romanMatch.group(2));
        if (lvl != null) return '$fam ${_levelToRoman(lvl)}';
      }

      // Arabic 1/2/3 in build package / trim context
      final arabicMatch = RegExp(
        r'\b(Premiere?|Reserve)\s+([123])\b(?=\s*(?:Equipment\s+Group|Package|Pkg|Trim|Series|AWD|FWD|RWD|4WD|:|\(|\||,|$))',
        caseSensitive: false,
      ).firstMatch(comments);
      if (arabicMatch != null) {
        final fam = arabicMatch.group(1)!.toLowerCase().startsWith('p')
            ? 'Premiere'
            : 'Reserve';
        final lvl = _normalizeLincolnLevelToken(arabicMatch.group(2));
        if (lvl != null) return '$fam ${_levelToRoman(lvl)}';
      }

      // Model-aware OEM Lincoln Equipment Group fallback (100A-103A, 200A-203A, 208A, 800A-801A)
      final eqMatch = RegExp(
        r'\b(?:Equipment\s+Group\s*([128]0[01238]A)|([128]0[01238]A)\s+(?:Equipment\s+Group|Package|Premiere?|Reserve|Standard|High))\b',
        caseSensitive: false,
      ).firstMatch(comments);
      if (eqMatch != null) {
        final eqCode = (eqMatch.group(1) ?? eqMatch.group(2) ?? '').trim();
        final mapped = mapLincolnEquipmentGroupToGranularTrim(
          eqCode,
          model: effectiveModel,
          year: inferredYear,
        );
        if (mapped.isNotEmpty) return mapped;
      }
    }

    // 3. Base Lincoln trim fallback (Premiere / Reserve / Black Label)
    for (final src in <String>[rawTrim, title]) {
      final baseDesc = parseLincolnTrimDescriptor(src, isLincoln: true);
      if (baseDesc != null) return baseDesc.canonical;
    }

    return rawTrim;
  }

  static String upgradeLincolnTitleWithGranularTrim(
    String rawTitle,
    String granularTrim,
  ) {
    final title = rawTitle.trim();
    final gran = granularTrim.trim();
    if (title.isEmpty || gran.isEmpty) return title;

    final desc = parseLincolnTrimDescriptor(gran, isLincoln: true);
    if (desc == null) return title;

    if (desc.family == 'Black Label') {
      if (RegExp(r'\bblack\s+label\b', caseSensitive: false).hasMatch(title)) {
        return title;
      }
      return '$title Black Label'.replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    if (desc.level != null) {
      final existingDesc = parseLincolnTrimDescriptor(title, isLincoln: true);
      if (existingDesc != null &&
          existingDesc.family == desc.family &&
          existingDesc.level == desc.level) {
        return title
            .replaceAll(
              RegExp(
                r'\b(?:premiere?|reserve)[\s-]+(?:iii|ii|i|[123])\b',
                caseSensitive: false,
              ),
              desc.canonical,
            )
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
      }
      final baseFamRegex = desc.family == 'Premiere'
          ? RegExp(
              r'\bpremiere?\b(?![\s-]+(?:iii|ii|i|[123])\b)',
              caseSensitive: false,
            )
          : RegExp(
              r'\breserve\b(?![\s-]+(?:iii|ii|i|[123])\b)',
              caseSensitive: false,
            );
      if (baseFamRegex.hasMatch(title)) {
        return title
            .replaceFirst(baseFamRegex, desc.canonical)
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
      }
      if (RegExp(r'\blincoln\b', caseSensitive: false).hasMatch(title)) {
        return '$title ${desc.canonical}'.replaceAll(RegExp(r'\s+'), ' ').trim();
      }
    }

    return title;
  }

  static Map<String, dynamic> upgradeLincolnVehicleTrimAndTitle(
    Map<String, dynamic> vehicle, {
    List<String> vdpLabels = const [],
    String fullCommentsClean = '',
    String extraText = '',
  }) {
    final make = vehicle['make']?.toString() ?? '';
    final model = vehicle['model']?.toString() ?? '';
    final title = vehicle['title']?.toString() ?? '';
    final trim = vehicle['trim']?.toString() ?? '';

    if (!isLincolnContext(
      make: make,
      model: model,
      title: title,
      trim: trim,
    )) {
      return vehicle;
    }

    final mergedComments = [fullCommentsClean, extraText]
        .where((s) => s.trim().isNotEmpty)
        .join(' | ');

    final granular = extractLincolnGranularTrim(
      vehicle,
      vdpLabels: vdpLabels,
      fullCommentsClean: mergedComments,
    );
    if (granular.isEmpty) return vehicle;

    final currentDesc = parseLincolnTrimDescriptor(trim, isLincoln: true);
    final nextDesc = parseLincolnTrimDescriptor(granular, isLincoln: true);
    final finalTrim = (currentDesc?.level != null && nextDesc?.level == null)
        ? currentDesc!.canonical
        : granular;

    final upgradedTitle = upgradeLincolnTitleWithGranularTrim(title, finalTrim);
    final highlights = (vehicle['highlights'] is List)
        ? (vehicle['highlights'] as List).map((e) => e.toString()).toList()
        : <String>[];
    if (nextDesc != null &&
        (nextDesc.level != null || nextDesc.family == 'Black Label') &&
        !highlights.any((h) => h.toLowerCase() == finalTrim.toLowerCase())) {
      highlights.insert(0, finalTrim);
    }

    return <String, dynamic>{
      ...vehicle,
      'trim': finalTrim,
      'title': upgradedTitle,
      if (vehicle.containsKey('highlights') || highlights.isNotEmpty)
        'highlights': highlights,
    };
  }

  static String extractTrimFromText(
    String text, {
    String currentModel = '',
    String currentMake = '',
    String model = '',
    String make = '',
  }) {
    if (text.trim().isEmpty) return '';
    final effModel = currentModel.trim().isNotEmpty ? currentModel : model;
    final effMake = currentMake.trim().isNotEmpty ? currentMake : make;
    var working = text;
    if (effModel.trim().isNotEmpty) {
      final escaped = RegExp.escape(effModel)
          .replaceAll(RegExp(r'[\s\\-]+'), r'[\s+-]*');
      working = working.replaceAll(
        RegExp('\\b$escaped\\b', caseSensitive: false),
        ' ',
      );
    }
    final lincolnCtx = isLincolnContext(
      make: effMake,
      model: effModel,
      title: text,
    );
    for (final tp in _trimPatterns) {
      if (tp.regex.hasMatch(working)) {
        if (tp.canonical == 'Premier' && lincolnCtx) {
          return 'Premiere';
        }
        return tp.canonical;
      }
    }
    final fordActiveCtx = effMake.trim().toLowerCase() == 'ford' ||
        RegExp(
          r'\b(?:ford|explorer|escape|expedition)\b',
          caseSensitive: false,
        ).hasMatch('$effModel $text');
    if (fordActiveCtx &&
        RegExp(
          r'\bactive\b(?!\s+(?:comfort|safety|recall|cruise|lane|park|grille|shutter|noise|suspension|exhaust|damping))',
          caseSensitive: false,
        ).hasMatch(working)) {
      return 'Active';
    }
    return '';
  }

  static ({int? minYear, int? maxYear}) _extractYearRange(String text) {
    if (text.trim().isEmpty) return (minYear: null, maxYear: null);
    final rangeMatch = RegExp(
      r'\b(20[12]\d)\s*(?:-|–|—|to|through|thru)\s*(20[12]\d)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (rangeMatch != null) {
      final y1 = int.parse(rangeMatch.group(1)!);
      final y2 = int.parse(rangeMatch.group(2)!);
      return (
        minYear: y1 < y2 ? y1 : y2,
        maxYear: y1 > y2 ? y1 : y2,
      );
    }

    final minPlus = RegExp(
      r'\b(20[12]\d)\s*(?:\+|or\s+newer|and\s+newer|and\s+up|up)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (minPlus != null) {
      return (minYear: int.parse(minPlus.group(1)!), maxYear: null);
    }

    final single = RegExp(r'\b(20[12]\d)\b').firstMatch(text);
    if (single != null) {
      final yr = int.parse(single.group(1)!);
      return (minYear: yr, maxYear: yr);
    }

    return (minYear: null, maxYear: null);
  }

  static int? _extractMaxMileage(String text) {
    if (text.trim().isEmpty) return null;
    final m = RegExp(
      r'(?:under|below|less\s+than|max|up\s+to|<=?)\s*(\d{1,3}(?:,\d{3})+|\d+(?:\.\d+)?)\s*(k)?\s*(?:miles?|mi\.?)\b|\b(\d{1,3}(?:,\d{3})+|\d+)\s*(k)\s*(?:miles?|mi\.?)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (m == null) return null;
    if (m.group(1) != null) {
      var v = double.tryParse(m.group(1)!.replaceAll(',', '')) ?? 0.0;
      if (m.group(2) != null || v < 500) v *= 1000.0;
      return v > 0 ? v.round() : null;
    }
    if (m.group(3) != null) {
      final v =
          (double.tryParse(m.group(3)!.replaceAll(',', '')) ?? 0.0) * 1000.0;
      return v > 0 ? v.round() : null;
    }
    return null;
  }

  static Map<String, dynamic> parseCriteriaMap(Map<String, dynamic> raw) {
    final featuresList = (raw['features'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((s) => s.isNotEmpty)
        .toList();
    final rawNotes = (raw['notes']?.toString() ?? '').trim();
    final combinedRaw = '$rawNotes ${featuresList.join(' ')}'.trim();

    final clauses = splitClauses(rawNotes);
    final strictClauses = clauses.where((c) => !isPreferenceClause(c)).toList();
    final preferenceClauses = clauses.where(isPreferenceClause).toList();
    final strictNotes = strictClauses.join(' ; ');
    final strictCombined = '$strictNotes ${featuresList.join(' ')}'.trim();
    final lowerAll = combinedRaw.toLowerCase();
    final lowerStrict = strictCombined.toLowerCase();

    var (:make, :model) = normalizeModelInput(
      raw['make']?.toString() ?? '',
      raw['model']?.toString() ?? '',
    );

    if (make.isEmpty && lowerAll.isNotEmpty) {
      for (final entry in knownMakes.entries) {
        final hit = entry.value.any((alias) {
          final pattern = alias.replaceAll('-', r'[-\s]?');
          return RegExp('\\b$pattern\\b', caseSensitive: false)
              .hasMatch(lowerAll);
        });
        if (hit) {
          make = entry.key;
          break;
        }
      }
    }

    if (model.isEmpty && combinedRaw.isNotEmpty) {
      for (final candidateText
          in [strictCombined, combinedRaw].where((s) => s.isNotEmpty)) {
        for (final entry in _modelPatterns) {
          if (make.isNotEmpty &&
              entry.make.toLowerCase() != make.toLowerCase()) {
            continue;
          }
          if (entry.regex.hasMatch(candidateText)) {
            model = entry.model;
            if (make.isEmpty) make = entry.make;
            break;
          }
        }
        if (model.isNotEmpty) break;
      }
      if (model.isEmpty) {
        for (final entry in _modelPatterns) {
          if (entry.regex.hasMatch(combinedRaw)) {
            model = entry.model;
            if (make.isEmpty) make = entry.make;
            break;
          }
        }
      }
    }

    final lincolnQueryCtx = isLincolnContext(
      make: make,
      model: model,
      title: combinedRaw,
      trim: raw['trim']?.toString() ?? '',
    );

    String trim = (raw['trim']?.toString() ?? '').trim();
    if (trim.isNotEmpty) {
      final lincolnExact = parseLincolnTrimDescriptor(
        trim,
        isLincoln: lincolnQueryCtx,
        exactOnly: true,
      );
      if (lincolnExact != null) {
        trim = lincolnExact.canonical;
      } else {
        final canonicalTrim = extractTrimFromText(
          trim,
          currentModel: model,
          currentMake: make,
        );
        if (canonicalTrim.isNotEmpty &&
            canonicalTrim.toLowerCase() == trim.toLowerCase()) {
          trim = canonicalTrim;
        }
      }
    } else {
      final inlineMakeModel =
          '${raw['make'] ?? ''} ${raw['model'] ?? ''}'.trim();
      if (inlineMakeModel.isNotEmpty) {
        trim = extractTrimFromText(
          inlineMakeModel,
          currentModel: model,
          currentMake: make,
        );
      }
      if (trim.isEmpty && strictCombined.isNotEmpty) {
        trim = extractTrimFromText(
          strictCombined,
          currentModel: model,
          currentMake: make,
        );
      }
    }

    final explicitBed = (raw['bedLength']?.toString() ?? '').trim();
    final bedLength = explicitBed.isNotEmpty
        ? explicitBed
        : (extractBedLengthFromQuery(strictCombined).isNotEmpty
            ? extractBedLengthFromQuery(strictCombined)
            : extractBedLengthFromQuery(combinedRaw));

    final explicitCab = (raw['cabStyle']?.toString() ?? '').trim();
    final cabStyle = explicitCab.isNotEmpty
        ? explicitCab
        : extractCabStyleFromText(strictCombined);

    final explicitDoors = normalizeDoorsInput(raw['doors']);
    final doors = explicitDoors.isNotEmpty
        ? explicitDoors
        : (extractDoorsFromQuery(strictCombined).isNotEmpty
            ? extractDoorsFromQuery(strictCombined)
            : extractDoorsFromQuery(combinedRaw));

    final explicitEngine = (raw['engineSpec']?.toString() ?? '').trim();
    final engineSpec = explicitEngine.isNotEmpty
        ? explicitEngine
        : extractEngineSpecFromText(strictNotes);

    double? minPrice = _parseSafeDouble(raw['minPrice']);
    if (minPrice != null && minPrice <= 0) minPrice = null;
    if (minPrice != null && minPrice > 0 && minPrice < 500) {
      minPrice = minPrice * 1000.0;
    }

    double? maxPrice = _parseSafeDouble(raw['maxPrice']);
    if (maxPrice != null && maxPrice <= 0) maxPrice = null;
    if (maxPrice != null && maxPrice > 0 && maxPrice < 500) {
      maxPrice = maxPrice * 1000.0;
    }

    if ((minPrice == null || maxPrice == null) && combinedRaw.isNotEmpty) {
      final bounds = extractPriceBoundsFromText(combinedRaw);
      if (minPrice == null && bounds.minPrice != null) {
        minPrice = bounds.minPrice;
      }
      if (maxPrice == null && bounds.maxPrice != null) {
        maxPrice = bounds.maxPrice;
      }
    }
    if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
      final tmp = minPrice;
      minPrice = maxPrice;
      maxPrice = tmp;
    }

    int? minYear = _parseSafeInt(raw['minYear']);
    int? maxYear = _parseSafeInt(raw['maxYear']);
    if (minYear != null && minYear <= 0) minYear = null;
    if (maxYear != null && maxYear <= 0) maxYear = null;
    if (minYear == null && maxYear == null && strictNotes.isNotEmpty) {
      final yr = _extractYearRange(strictNotes);
      minYear = yr.minYear;
      maxYear = yr.maxYear;
    }

    int? maxMileage = _parseSafeInt(raw['maxMileage']);
    if (maxMileage != null && maxMileage <= 0) maxMileage = null;
    if (maxMileage == null && combinedRaw.isNotEmpty) {
      maxMileage = _extractMaxMileage(combinedRaw);
    }

    String condition = (raw['condition']?.toString() ?? 'Any').trim();
    if (condition.isEmpty) condition = 'Any';
    if (condition == 'Any' && lowerStrict.isNotEmpty) {
      final hasMixed = RegExp(
        r'\bnew\s+(?:or|and)\s+(?:used|pre-?owned)\b|\b(?:pre-?owned|used)\s+or\s+cpo\b',
        caseSensitive: false,
      ).hasMatch(lowerStrict);
      if (!hasMixed) {
        if (RegExp(r'\bcpo\b|\bcertified\s+pre-?owned\b', caseSensitive: false)
            .hasMatch(lowerStrict)) {
          condition = 'CPO';
        } else if (RegExp(r'\b(?:pre-?owned|used)\b', caseSensitive: false)
            .hasMatch(lowerStrict)) {
          condition = 'Pre-Owned';
        } else if (RegExp(r'\bnew\b', caseSensitive: false)
                .hasMatch(lowerStrict) &&
            !RegExp(r'\blike\s+new\b', caseSensitive: false)
                .hasMatch(lowerStrict)) {
          condition = 'New';
        }
      }
    }

    String drivetrain = (raw['drivetrain']?.toString() ?? 'Any').trim();
    if (drivetrain.isEmpty) drivetrain = 'Any';
    if (drivetrain == 'Any' && lowerStrict.isNotEmpty) {
      if (RegExp(
        r'\b(?:4wd|4x4|four[\s-]wheel[\s-]drive|4[\s-]wheel[\s-]drive)\b',
        caseSensitive: false,
      ).hasMatch(lowerStrict)) {
        drivetrain = '4WD';
      } else if (RegExp(
        r'\b(?:awd|all[\s-]wheel[\s-]drive)\b',
        caseSensitive: false,
      ).hasMatch(lowerStrict)) {
        drivetrain = 'AWD';
      } else if (RegExp(
        r'\b(?:rwd|2wd|4x2|rear[\s-]wheel[\s-]drive)\b',
        caseSensitive: false,
      ).hasMatch(lowerStrict)) {
        drivetrain = 'RWD';
      } else if (RegExp(
        r'\b(?:fwd|front[\s-]wheel[\s-]drive)\b',
        caseSensitive: false,
      ).hasMatch(lowerStrict)) {
        drivetrain = 'FWD';
      }
    }

    String transmission = normalizeTransmissionSpec(raw['transmission']);
    if (transmission == 'Any' && strictCombined.isNotEmpty) {
      final extractedTrans = extractTransmissionFromText(strictCombined);
      if (extractedTrans.isNotEmpty) {
        transmission = extractedTrans;
      }
    }

    String vehicleType = normalizeVehicleTypeSpec(raw['vehicleType']);
    if (vehicleType == 'Any' && strictNotes.isNotEmpty) {
      final extractedType = extractVehicleTypeFromText(
        strictNotes,
        resolvedMake: make,
        resolvedModel: model,
      );
      if (extractedType.isNotEmpty) {
        vehicleType = extractedType;
      }
    }

    final explicitColors = parseExteriorColors(
      (raw['exteriorColors'] is List &&
              (raw['exteriorColors'] as List).isNotEmpty)
          ? raw['exteriorColors']
          : raw['exteriorColor'],
    );
    final parsedNoteColors =
        explicitColors.isEmpty && strictNotes.isNotEmpty
            ? parseExteriorColors(_extractColorFromStrictNotes(strictNotes))
            : const <String>[];
    final exteriorColors =
        explicitColors.isNotEmpty ? explicitColors : parsedNoteColors;
    final exteriorColor = exteriorColors.join(', ');

    final locationHints =
        locationKeywords.where((loc) => lowerAll.contains(loc)).toList();
    final strictPackages = _strictPackageRules
        .where((r) => r.regex.hasMatch(strictCombined))
        .map((r) => r.label)
        .toList();

    return <String, dynamic>{
      ...raw,
      'condition': condition,
      'vehicleType': vehicleType,
      'minYear': minYear,
      'maxYear': maxYear,
      'make': make,
      'model': model,
      'trim': trim,
      'doors': doors,
      'bedLength': bedLength,
      'cabStyle': cabStyle,
      'engineSpec': engineSpec,
      'minPrice': minPrice,
      'maxPrice': maxPrice,
      'maxMileage': maxMileage,
      'drivetrain': drivetrain,
      'transmission': transmission,
      'exteriorColor': exteriorColor,
      'exteriorColors': exteriorColors,
      'features': featuresList,
      'notes': rawNotes,
      'locationHints': locationHints,
      'strictPackages': strictPackages,
      'preferenceClauses': preferenceClauses,
    };
  }

  static double? _parsePriceCandidateValue(
    String? rawNumStr,
    String? kSuffix,
    bool hasDollarSign,
  ) {
    if (rawNumStr == null || rawNumStr.trim().isEmpty) return null;
    final cleanStr = rawNumStr.trim();
    final hasComma = cleanStr.contains(',');
    var val = double.tryParse(cleanStr.replaceAll(',', ''));
    if (val == null || !val.isFinite || val <= 0) return null;
    final hasK = kSuffix != null && kSuffix.trim().isNotEmpty;
    if (hasK) {
      val *= 1000.0;
    } else if (hasDollarSign && val < 500) {
      val *= 1000.0;
    }
    if (val < 1000) return null;
    if (!hasDollarSign && !hasK && !hasComma && val >= 1900 && val <= 2100) {
      return null;
    }
    return val;
  }

  /// Extracts `minPrice` and/or `maxPrice` from natural-language search queries
  /// (e.g. `"over $35k"`, `"between $25,000 and $40,000"`, `"$30k - $50k"`, `"under $60k"`).
  static ({double? minPrice, double? maxPrice}) extractPriceBoundsFromText(
    String text,
  ) {
    final s = text.trim();
    if (s.isEmpty) return (minPrice: null, maxPrice: null);

    double? extractedMin;
    double? extractedMax;

    final rangeReg = RegExp(
      r'(?:between\s+|from\s+)?(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\s*(?:to|and|through|thru|[-–—])\s*(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\b(?![\d]|,\d|\.\d|\s*(?:k\b|thousand\b|mi\b|miles?\b|km\b|doors?\b|dr\b|ft\b|feet\b|foot\b|speed\b))',
      caseSensitive: false,
    );
    for (final rm in rangeReg.allMatches(s)) {
      final d1 = rm.group(1) != null;
      final n1 = rm.group(2) ?? '';
      final k1 = rm.group(3) ?? '';
      final d2 = rm.group(4) != null;
      final n2 = rm.group(5) ?? '';
      final k2 = rm.group(6) ?? '';
      final fullMatch = (rm.group(0) ?? '').trim();
      final hasPriceSignal = d1 ||
          d2 ||
          k1.isNotEmpty ||
          k2.isNotEmpty ||
          n1.contains(',') ||
          n2.contains(',') ||
          RegExp(r'^(?:between|from)', caseSensitive: false).hasMatch(fullMatch);
      if (!hasPriceSignal) continue;
      final rawFirst = double.tryParse(n1.replaceAll(',', '')) ?? 0.0;
      final effectiveK1 =
          k1.isNotEmpty ? k1 : (k2.isNotEmpty && rawFirst < 500 ? 'k' : '');
      final v1 = _parsePriceCandidateValue(n1, effectiveK1, d1 || d2);
      final v2 = _parsePriceCandidateValue(n2, k2, d2 || d1);
      if (v1 != null && v2 != null && v1 >= 1000 && v2 >= 1000) {
        extractedMin = v1 < v2 ? v1 : v2;
        extractedMax = v1 > v2 ? v1 : v2;
        break;
      }
    }

    if (extractedMin == null) {
      final minReg = RegExp(
        r'(?:\b(?:over|above|minimum(?:\s+price)?(?:\s+of)?|min(?:\s+price)?(?:\s+of)?|at\s+least|more\s+than|starting\s+(?:at|from)|priced?\s+from)|>=?)\s*(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\b(?![\d]|,\d|\.\d|\s*(?:k\b|thousand\b|mi\b|miles?\b|km\b))|(\$\s*)(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\s*\+',
        caseSensitive: false,
      );
      final minM = minReg.firstMatch(s);
      if (minM != null) {
        if (minM.group(2) != null) {
          final hasDollar = minM.group(1) != null;
          final numStr = minM.group(2)!;
          final numVal = double.tryParse(numStr.replaceAll(',', '')) ?? 0.0;
          final kStr = minM.group(3);
          final impliedK =
              (kStr == null || kStr.isEmpty) && numVal > 0 && numVal < 500
                  ? 'k'
                  : kStr;
          final v = _parsePriceCandidateValue(numStr, impliedK, hasDollar);
          if (v != null) extractedMin = v;
        } else if (minM.group(5) != null) {
          final v = _parsePriceCandidateValue(
            minM.group(5),
            minM.group(6),
            minM.group(4) != null,
          );
          if (v != null) extractedMin = v;
        }
      }
    }

    if (extractedMax == null) {
      final maxReg = RegExp(
        r'(?:\b(?:under|below|max(?:\s+price)?(?:\s+of)?|maximum(?:\s+price)?(?:\s+of)?|up\s+to|less\s+than|no\s+more\s+than|around|budget(?:\s+of)?)|<=?)\s*(\$\s*)?(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)?\b(?![\d]|,\d|\.\d|\s*(?:k\b|thousand\b|mi\b|miles?\b|km\b))',
        caseSensitive: false,
      );
      final maxM = maxReg.firstMatch(s);
      if (maxM != null && maxM.group(2) != null) {
        final hasDollar = maxM.group(1) != null;
        final numStr = maxM.group(2)!;
        final numVal = double.tryParse(numStr.replaceAll(',', '')) ?? 0.0;
        final kStr = maxM.group(3);
        final impliedK =
            (kStr == null || kStr.isEmpty) && numVal > 0 && numVal < 500
                ? 'k'
                : kStr;
        final v = _parsePriceCandidateValue(numStr, impliedK, hasDollar);
        if (v != null) extractedMax = v;
      }
    }

    if (extractedMin == null && extractedMax == null) {
      final standaloneReg = RegExp(
        r'\$\s*(\d+(?:,\d{3})*(?:\.\d+)?)\s*(k|thousand)\b(?!\s*\+)|\$\s*(\d{1,3}(?:,\d{3})+)\b(?!\s*\+)',
        caseSensitive: false,
      );
      final sm = standaloneReg.firstMatch(s);
      if (sm != null) {
        if (sm.group(1) != null) {
          final v = _parsePriceCandidateValue(sm.group(1), sm.group(2), true);
          if (v != null) extractedMax = v;
        } else if (sm.group(3) != null) {
          final v = _parsePriceCandidateValue(sm.group(3), '', true);
          if (v != null) extractedMax = v;
        }
      }
    }

    return (minPrice: extractedMin, maxPrice: extractedMax);
  }

  /// Builds human-readable chips describing what criteria the app understood
  /// from the natural language field + form inputs for live UI preview.
  static List<String> buildPreviewChips(Map<String, dynamic> raw) {
    final parsed = parseCriteriaMap(raw);
    final chips = <String>[];

    final cond = parsed['condition']?.toString() ?? 'Any';
    if (cond.isNotEmpty && cond != 'Any') {
      chips.add('Condition: $cond');
    }
    final vType = parsed['vehicleType']?.toString() ?? 'Any';
    if (vType.isNotEmpty && vType != 'Any') {
      chips.add('Type: $vType');
    }
    final minY = parsed['minYear'] as int?;
    final maxY = parsed['maxYear'] as int?;
    if (minY != null && maxY != null) {
      chips.add('Year: ${minY == maxY ? '$minY' : '$minY–$maxY'}');
    } else if (minY != null) {
      chips.add('Year: $minY+');
    } else if (maxY != null) {
      chips.add('Year: Up to $maxY');
    }

    final make = parsed['make']?.toString() ?? '';
    if (make.isNotEmpty) chips.add('Make: $make');

    final model = parsed['model']?.toString() ?? '';
    if (model.isNotEmpty) chips.add('Model: $model');

    final trim = parsed['trim']?.toString() ?? '';
    if (trim.isNotEmpty) chips.add('Trim: $trim');

    final doors = parsed['doors']?.toString() ?? '';
    if (doors.isNotEmpty) chips.add('Doors: ${formatDoorsLabel(doors)}');

    final bed = parsed['bedLength']?.toString() ?? '';
    if (bed.isNotEmpty) chips.add('Bed: ${formatBedLengthLabel(bed)}');

    final cab = parsed['cabStyle']?.toString() ?? '';
    if (cab.isNotEmpty) chips.add('Cab: $cab');

    final trans = parsed['transmission']?.toString() ?? 'Any';
    if (trans.isNotEmpty && trans != 'Any') {
      chips.add('Transmission: $trans');
    }

    final dt = parsed['drivetrain']?.toString() ?? 'Any';
    if (dt.isNotEmpty && dt != 'Any') chips.add('Drivetrain: $dt');

    final engine = parsed['engineSpec']?.toString() ?? '';
    if (engine.isNotEmpty) chips.add('Engine: $engine');

    final colorsList = parseExteriorColors(parsed['exteriorColors'] ?? parsed['exteriorColor']);
    if (colorsList.length == 1) {
      chips.add('Color: ${colorsList.first}');
    } else if (colorsList.length > 1) {
      chips.add('Colors: ${colorsList.join(', ')}');
    }

    String fmtDollars(double v) => v
        .round()
        .toString()
        .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    final minP = parsed['minPrice'] as double?;
    final maxP = parsed['maxPrice'] as double?;
    if (minP != null && minP > 0 && maxP != null && maxP > 0) {
      chips.add('Price: \$${fmtDollars(minP)}–\$${fmtDollars(maxP)}');
    } else if (minP != null && minP > 0) {
      chips.add('Min Price: \$${fmtDollars(minP)}');
    } else if (maxP != null && maxP > 0) {
      chips.add('Max Price: \$${fmtDollars(maxP)}');
    }

    final maxMi = parsed['maxMileage'] as int?;
    if (maxMi != null && maxMi > 0) {
      chips.add('Max Miles: $maxMi mi');
    }

    final pkgs = (parsed['strictPackages'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    for (final p in pkgs) {
      chips.add(p);
    }

    return chips;
  }

  static List<String> expandPrestonModelVariants(String make, String model) {
    final m = model.trim();
    if (m.isEmpty) return const [];
    final variants = <String>{m};

    final sd =
        RegExp(r'^f[\s-]*([2345]50)$', caseSensitive: false).firstMatch(m);
    if (sd != null) {
      final num = sd.group(1)!;
      variants.add('F-$num');
      variants.add('Super Duty F-$num');
      variants.add('Super Duty F-$num SRW');
      variants.add('Super Duty F-$num DRW');
      variants.add('F-$num Super Duty');
    } else if (RegExp(r'^f[\s-]*150$', caseSensitive: false).hasMatch(m)) {
      variants.add('F-150');
    } else if (RegExp(r'^(?:mustang\s+)?mach[\s-]*e$', caseSensitive: false)
        .hasMatch(m)) {
      variants.add('Mustang Mach-E');
    } else if (RegExp(r'^cx[\s-]*(\d+)$', caseSensitive: false).hasMatch(m)) {
      final num = RegExp(r'\d+').firstMatch(m)!.group(0)!;
      variants.add('CX-$num');
      variants.add('Mazda CX-$num');
    } else if (RegExp(r'^mazda\s*3$', caseSensitive: false).hasMatch(m)) {
      variants.add('Mazda3');
      variants.add('Mazda3 Sedan');
      variants.add('Mazda3 Hatchback');
    } else if (RegExp(r'^(?:mx[\s-]*5(?:\s+miata)?|miata)$',
            caseSensitive: false)
        .hasMatch(m)) {
      variants.add('Mazda MX-5 Miata');
      variants.add('Mazda MX-5 Miata RF');
    } else if (make.toLowerCase() == 'ram' &&
        RegExp(r'^(1500|2500|3500)$').hasMatch(m)) {
      variants.add(m);
      variants.add('Ram $m');
    } else if (RegExp(r'^silverado\s*2500', caseSensitive: false).hasMatch(m)) {
      variants.add('Silverado 2500 HD');
      variants.add('Silverado 2500HD');
    }

    return variants.toList();
  }

  static String _compactAlnum(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static bool doesVehicleMatchModel(
    String targetModel,
    Map<String, dynamic> vehicle,
  ) {
    final cleanTarget = targetModel.trim();
    if (cleanTarget.isEmpty) return true;

    final vModel = (vehicle['model']?.toString() ?? '').trim();
    final vTitle = (vehicle['title']?.toString() ?? '').trim();
    final combinedLower = '$vModel $vTitle'.toLowerCase();
    final targetLower = cleanTarget.toLowerCase();

    if (targetLower == 'bronco' &&
        RegExp(r'\bbronco\s+sport\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'mustang' &&
        RegExp(r'\bmach[\s-]*e\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'cherokee' &&
        RegExp(r'\bgrand\s+cherokee\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'grand cherokee' &&
        RegExp(r'\bgrand\s+cherokee\s+l\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'wagoneer' &&
        RegExp(r'\bgrand\s+wagoneer\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'corolla' &&
        RegExp(r'\bcorolla\s+cross\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'highlander' &&
        RegExp(r'\bgrand\s+highlander\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (targetLower == 'navigator' &&
        RegExp(r'\bnavigator\s+l\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }
    if (RegExp(r'^f[\s-]*150$', caseSensitive: false).hasMatch(cleanTarget) &&
        RegExp(r'\blightning\b', caseSensitive: false)
            .hasMatch(combinedLower)) {
      return false;
    }

    final fMatch = RegExp(r'^f[\s-]*(\d{3})$', caseSensitive: false)
        .firstMatch(cleanTarget);
    if (fMatch != null) {
      final num = fMatch.group(1)!;
      return RegExp('\\bf[\\s+-]*$num\\b', caseSensitive: false)
          .hasMatch(combinedLower);
    }

    final cxMatch = RegExp(r'^cx[\s-]*(\d+)$', caseSensitive: false)
        .firstMatch(cleanTarget);
    if (cxMatch != null) {
      final num = cxMatch.group(1)!;
      return RegExp('\\bcx[\\s-]*$num\\b', caseSensitive: false)
          .hasMatch(combinedLower);
    }

    final normTokens = cleanTarget
        .toLowerCase()
        .replaceAll(RegExp(r'[-+]'), ' ')
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    final hayWords = combinedLower.replaceAll(RegExp(r'[-+®™]'), ' ');
    final allBounded = normTokens.every(
      (tok) => RegExp('\\b${RegExp.escape(tok)}\\b', caseSensitive: false)
          .hasMatch(hayWords),
    );
    if (allBounded) return true;

    final targetCompact = _compactAlnum(cleanTarget);
    final vModelCompact = _compactAlnum(vModel);
    if (targetCompact.length >= 3 && vModelCompact == targetCompact) {
      return true;
    }

    return false;
  }

  static bool doesVehicleMatchTrim(
    String targetTrim,
    Map<String, dynamic> vehicle,
  ) {
    final cleanTrim = targetTrim.replaceAll(RegExp(r'[®™]'), '').trim();
    if (cleanTrim.isEmpty) return true;

    final vehIsLincoln = isLincolnContext(
      make: vehicle['make']?.toString() ?? '',
      model: vehicle['model']?.toString() ?? '',
      title: vehicle['title']?.toString() ?? '',
      trim: vehicle['trim']?.toString() ?? '',
    );
    final targetLincolnDesc = parseLincolnTrimDescriptor(
      cleanTrim,
      isLincoln: vehIsLincoln,
      exactOnly: true,
    );

    if (vehIsLincoln && targetLincolnDesc != null) {
      final resolvedVehTrim = extractLincolnGranularTrim(vehicle);
      final vehDesc =
          parseLincolnTrimDescriptor(resolvedVehTrim, isLincoln: true);
      if (vehDesc == null || vehDesc.family != targetLincolnDesc.family) {
        return false;
      }
      if (targetLincolnDesc.level != null) {
        return vehDesc.level == targetLincolnDesc.level;
      }
      return true;
    }

    final anyLincolnGranular = parseLincolnTrimDescriptor(
      cleanTrim,
      isLincoln: true,
      exactOnly: true,
    );
    if (anyLincolnGranular != null &&
        anyLincolnGranular.level != null &&
        !vehIsLincoln) {
      return false;
    }

    final vTrimClean = (vehicle['trim']?.toString() ?? '')
        .replaceAll(RegExp(r'[®™]'), '')
        .trim();
    final vTitleClean = (vehicle['title']?.toString() ?? '')
        .replaceAll(RegExp(r'[®™]'), '')
        .trim();

    final escaped =
        RegExp.escape(cleanTrim).replaceAll(RegExp(r'[\s\\-]+'), r'[\s-]+');
    final boundaryRegex =
        RegExp('\\b$escaped\\b(?![-\\w])', caseSensitive: false);

    if (vTrimClean.isNotEmpty) {
      return boundaryRegex.hasMatch(vTrimClean) ||
          boundaryRegex.hasMatch(vTitleClean);
    }
    return boundaryRegex.hasMatch(vTitleClean);
  }

  static bool doesVehicleMatchCabStyle(
    String targetCabStyle,
    Map<String, dynamic> vehicle,
  ) {
    if (targetCabStyle.trim().isEmpty) return true;
    final existingCab = (vehicle['cabStyle']?.toString() ?? '').trim();
    final vCab = existingCab.isNotEmpty
        ? existingCab
        : extractCabStyleFromText(
            '${vehicle['bodyStyle'] ?? ''} ${vehicle['title'] ?? ''} ${vehicle['commentsSummary'] ?? ''}',
          );
    return vCab == targetCabStyle;
  }

  static bool doesVehicleMatchDoors(
    String targetDoors,
    Map<String, dynamic> vehicle,
  ) {
    final cleanTarget = normalizeDoorsInput(targetDoors);
    if (cleanTarget.isEmpty) return true;
    final existingDoors = normalizeDoorsInput(vehicle['doors']);
    final vDoors = existingDoors.isNotEmpty
        ? existingDoors
        : extractDoorsFromVehicle(
            vehicle,
            fullCommentsClean:
                (vehicle['fullCommentsSearchText'] ??
                        vehicle['commentsSummary'] ??
                        '')
                    .toString(),
          );
    if (vDoors.isEmpty) return false;
    if (cleanTarget == '5') {
      final bodyHay =
          '${vehicle['bodyStyle'] ?? ''} ${vehicle['bodyType'] ?? ''} ${vehicle['title'] ?? ''}';
      return vDoors == '5' ||
          (vDoors == '4' &&
              RegExp(
                r'\b(?:hatchback|sportback|liftback|5[-\s]*dr)\b',
                caseSensitive: false,
              ).hasMatch(bodyHay));
    }
    return vDoors == cleanTarget;
  }

  static bool doesVehicleMatchEngine(
    String targetEngineSpec,
    Map<String, dynamic> vehicle,
  ) {
    if (targetEngineSpec.trim().isEmpty) return true;
    final hl = (vehicle['highlights'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .join(' ');
    final hay =
        '${vehicle['engine'] ?? ''} ${vehicle['fuelType'] ?? ''} ${vehicle['title'] ?? ''} $hl ${vehicle['fullCommentsSearchText'] ?? vehicle['commentsSummary'] ?? ''}'
            .toLowerCase();

    final spec = targetEngineSpec.trim().toLowerCase();
    if (spec == 'v8') {
      return RegExp(
        r'\bv8\b|\b8\s*cylinder\b|\b5\.0\s*l?\b|\b7\.3\s*l?\b|\b6\.8\s*l?\b|\b6\.2\s*l?\b',
        caseSensitive: false,
      ).hasMatch(hay);
    }
    if (spec == 'v6') {
      return RegExp(
        r'\bv6\b|\b6\s*cylinder\b|\b3\.5\s*l?\b|\b2\.7\s*l?\b|\becoboost\b',
        caseSensitive: false,
      ).hasMatch(hay);
    }
    if (spec == 'diesel') {
      return RegExp(
        r'\bdiesel\b|\bpower\s*stroke\b|\bduramax\b|\bcummins\b|\b6\.7\s*l?\b',
        caseSensitive: false,
      ).hasMatch(hay);
    }
    if (spec == 'hybrid') {
      return RegExp(r'\bhybrid\b|\bpower\s*boost\b', caseSensitive: false)
          .hasMatch(hay);
    }
    if (spec == 'phev') {
      return RegExp(r'\bplug[\s-]*in\s+hybrid\b|\bphev\b', caseSensitive: false)
          .hasMatch(hay);
    }
    if (spec == 'ecoboost') {
      return RegExp(r'\becoboost\b|\bturbo\b|\bv6\s+cylinder\b',
              caseSensitive: false)
          .hasMatch(hay);
    }
    if (spec.endsWith('l')) {
      final num = spec.substring(0, spec.length - 1).replaceAll('.', r'\.');
      return RegExp('\\b$num\\s*l?\\b', caseSensitive: false).hasMatch(hay);
    }
    return hay.contains(spec);
  }

  static bool _doesSingleColorMatchVehicle(
    String singleColorLower,
    String vColorLower,
  ) {
    if (singleColorLower.isEmpty) return true;
    if (singleColorLower == 'gray' || singleColorLower == 'grey') {
      return vColorLower.contains('gray') ||
          vColorLower.contains('grey') ||
          vColorLower.contains('slate') ||
          vColorLower.contains('magnetic') ||
          vColorLower.contains('carbonized') ||
          vColorLower.contains('charcoal') ||
          vColorLower.contains('graphite');
    }
    if (singleColorLower == 'white') {
      return vColorLower.contains('white') ||
          vColorLower.contains('ivory') ||
          vColorLower.contains('pearl') ||
          vColorLower.contains('oxford');
    }
    if (singleColorLower == 'black') {
      return vColorLower.contains('black') ||
          vColorLower.contains('ebony') ||
          vColorLower.contains('onyx') ||
          vColorLower.contains('obsidian') ||
          vColorLower.contains('agate');
    }
    if (singleColorLower == 'silver') {
      return vColorLower.contains('silver') ||
          vColorLower.contains('ingot') ||
          vColorLower.contains('billet') ||
          vColorLower.contains('aluminum');
    }
    if (singleColorLower == 'blue') {
      return vColorLower.contains('blue') ||
          vColorLower.contains('navy') ||
          vColorLower.contains('azure') ||
          vColorLower.contains('cobalt') ||
          vColorLower.contains('sapphire') ||
          vColorLower.contains('antimatter') ||
          vColorLower.contains('velocity');
    }
    if (singleColorLower == 'red') {
      return vColorLower.contains('red') ||
          vColorLower.contains('crimson') ||
          vColorLower.contains('ruby') ||
          vColorLower.contains('scarlet') ||
          vColorLower.contains('maroon') ||
          vColorLower.contains('burgundy');
    }
    if (singleColorLower == 'burgundy') {
      return vColorLower.contains('burgundy') ||
          vColorLower.contains('maroon') ||
          vColorLower.contains('crimson') ||
          vColorLower.contains('wine') ||
          vColorLower.contains('merlot');
    }
    if (singleColorLower == 'green') {
      return vColorLower.contains('green') ||
          vColorLower.contains('olive') ||
          vColorLower.contains('emerald') ||
          vColorLower.contains('forest') ||
          vColorLower.contains('sage') ||
          vColorLower.contains('eruption');
    }
    if (singleColorLower == 'brown') {
      return vColorLower.contains('brown') ||
          vColorLower.contains('bronze') ||
          vColorLower.contains('copper') ||
          vColorLower.contains('mocha') ||
          vColorLower.contains('espresso') ||
          vColorLower.contains('kodiak') ||
          vColorLower.contains('mahogany');
    }
    if (singleColorLower == 'tan') {
      return vColorLower.contains('tan') ||
          vColorLower.contains('beige') ||
          vColorLower.contains('sand') ||
          vColorLower.contains('dune') ||
          vColorLower.contains('cashmere') ||
          vColorLower.contains('terrain');
    }
    if (singleColorLower == 'gold') {
      return vColorLower.contains('gold') ||
          vColorLower.contains('champagne') ||
          vColorLower.contains('amber');
    }
    return vColorLower.contains(singleColorLower);
  }

  static bool doesVehicleMatchColor(
    Object? targetColor,
    Map<String, dynamic> vehicle,
  ) {
    final colors = parseExteriorColors(targetColor);
    if (colors.isEmpty) return true;
    final vColor = (vehicle['exteriorColor']?.toString() ?? '').toLowerCase();
    if (vColor.isEmpty) return false;
    return colors.any(
      (c) => _doesSingleColorMatchVehicle(c.toLowerCase(), vColor),
    );
  }

  static bool doesVehicleMatchDrivetrain(
    String targetDrivetrain,
    Map<String, dynamic> vehicle,
  ) {
    final targetDt = targetDrivetrain.trim().toUpperCase();
    if (targetDt.isEmpty || targetDt == 'ANY') return true;
    final vDt = (vehicle['drivetrain']?.toString() ?? '').toUpperCase();
    final hl = (vehicle['highlights'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .join(' ');
    final hay =
        '$vDt $hl ${vehicle['commentsSummary'] ?? ''}'.toUpperCase();

    if (targetDt == '4WD') {
      return vDt == '4WD' ||
          vDt == 'AWD / 4WD' ||
          hay.contains('4WD') ||
          hay.contains('4X4') ||
          hay.contains('FOUR WHEEL DRIVE') ||
          hay.contains('4-WHEEL DRIVE');
    }
    if (targetDt == 'AWD') {
      return vDt == 'AWD' ||
          vDt == 'AWD / 4WD' ||
          hay.contains('AWD') ||
          hay.contains('ALL WHEEL DRIVE') ||
          hay.contains('ALL-WHEEL DRIVE');
    }
    if (targetDt == 'RWD') {
      return vDt == 'RWD' ||
          hay.contains('RWD') ||
          hay.contains('REAR WHEEL DRIVE') ||
          hay.contains('2WD');
    }
    if (targetDt == 'FWD') {
      return vDt == 'FWD' ||
          hay.contains('FWD') ||
          hay.contains('FRONT WHEEL DRIVE');
    }
    return vDt == targetDt || hay.contains(targetDt);
  }

  static bool doesVehicleMatchStrictPackages(
    List<String> strictPackages,
    Map<String, dynamic> vehicle,
  ) {
    if (strictPackages.isEmpty) return true;
    final hl = (vehicle['highlights'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .join(' ');
    final hay =
        '${vehicle['title'] ?? ''} ${vehicle['trim'] ?? ''} $hl ${vehicle['fullCommentsSearchText'] ?? vehicle['commentsSummary'] ?? ''}';

    for (final label in strictPackages) {
      final rule = _strictPackageRules
          .where((r) => r.label == label)
          .firstOrNull;
      if (rule != null && !rule.matchRegex.hasMatch(hay)) {
        return false;
      }
    }
    return true;
  }

  static String normalizeTransmissionSpec(Object? raw) {
    final s = (raw?.toString() ?? '').trim().toLowerCase();
    if (s.isEmpty || s == 'any' || s == 'all' || s == 'either') {
      return 'Any';
    }
    if (s == 'manual' ||
        s == 'mt' ||
        s == 'm/t' ||
        s == 'stick' ||
        s == 'stick shift' ||
        s == 'standard' ||
        s == 'manual transmission') {
      return 'Manual';
    }
    if (s == 'automatic' ||
        s == 'auto' ||
        s == 'at' ||
        s == 'a/t' ||
        s == 'cvt' ||
        s == 'ecvt' ||
        s == 'automatic transmission') {
      return 'Automatic';
    }
    final classified = classifyTransmissionString(s);
    return classified.isNotEmpty ? classified : 'Any';
  }

  static String formatTransmissionLabel(String? raw) {
    final norm = normalizeTransmissionSpec(raw);
    if (norm == 'Manual') return 'Manual Transmission';
    if (norm == 'Automatic') return 'Automatic Transmission';
    return '';
  }

  static String extractTransmissionFromText(String text) {
    if (text.trim().isEmpty) return '';
    // Strip non-transmission uses of "manual" or paddle-shift automatic phrases first
    final cleaned = text
        .replaceAll(
          RegExp(
            r"\b(?:auto[\s-]*shift\s+manual|automatic\s*w/?\s*manual(?:\s+shift)?|manual\s+shift\s+mode|shiftable\s+automatic|owner'?s\s+manual|owners\s+manual|service\s+manual|manual\s+(?:tilt|telescop\w*|fold\w*|mirror\w*|seat\w*|lumbar|window\w*|lock\w*|climate|air|a/c|liftgate|tailgate|sliding|sunshade|regen\w*|mode|leveling))\b",
            caseSensitive: false,
          ),
          ' ',
        )
        .trim();
    if (cleaned.isEmpty) return '';

    final hasAuto = RegExp(
      r'\b(?:\d{1,2}[\s-]*speed\s+auto(?:matic)?|automatic\s+transmission|auto(?:matic)?\s+trans(?:mission)?|continuously\s+variable|\be?cvt\b|torqshift|selectshift|powershift|dual[\s-]*clutch|\ba/t\b|\bautomatic\b)\b',
      caseSensitive: false,
    ).hasMatch(cleaned);
    final hasManual = RegExp(
      r'\b(?:[4567][\s-]*speed\s+manual|[4567][\s-]*spd\s+manual|manual\s+trans(?:mission)?|manual\s+gearbox|stick\s*shift|standard\s+transmission|\bm/t\b|\bmanual\b)\b',
      caseSensitive: false,
    ).hasMatch(cleaned);

    if (hasManual && !hasAuto) return 'Manual';
    if (hasAuto && !hasManual) return 'Automatic';
    return '';
  }

  static String classifyTransmissionString(String rawTrans) {
    final s = rawTrans.trim();
    if (s.isEmpty) return '';
    final upper = s.toUpperCase();
    if (upper == 'N/A' ||
        upper == 'NA' ||
        upper == 'NULL' ||
        upper == 'NONE' ||
        upper == 'UNSPECIFIED' ||
        upper == 'UNKNOWN') {
      return '';
    }
    if (upper == 'A' || upper == 'AT' || upper == 'A/T') return 'Automatic';
    if (upper == 'M' || upper == 'MT' || upper == 'M/T') return 'Manual';

    // Dual-clutch / paddle-shift automatics labeled "Auto-Shift Manual" or "Automatic w/Manual Shift"
    if (RegExp(
      r'auto[\s-]*shift\s+manual|automatic\s*w/?\s*manual|manual\s+shift\s+mode|shiftable\s+automatic|automated\s+manual|dual[\s-]*clutch|\bdct\b|\bpdk\b|\bdsg\b|selectshift|shiftronic|tiptronic|steptronic|geartronic|sportronic|torqshift',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Automatic';
    }

    if (RegExp(
      r'\bauto(?:matic)?\b|\be?cvt[\w-]*\b|continuously\s+variable|\bvariable\b|direct[\s-]*drive|single[\s-]*speed|\b1[\s-]*speed\b|\ba/t\b|hydramatic',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Automatic';
    }

    if (RegExp(
      r'\bmanual\b|\b[4567][\s-]*spd\s*mt\b|\bm/t\b|stick\s*shift|\btremec\b|\bgetrag\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Manual';
    }

    return '';
  }

  static String classifyVehicleTransmission(Map<String, dynamic> vehicle) {
    final directRaw = (vehicle['transmission'] ??
            vehicle['VehicleTransmission'] ??
            vehicle['VehicleTrans'] ??
            vehicle['Transmission'] ??
            '')
        .toString()
        .trim();
    final directClass = classifyTransmissionString(directRaw);
    if (directClass.isNotEmpty) return directClass;

    // Pure battery-electric vehicles (Mach-E, F-150 Lightning, Equinox EV, IONIQ 5/6) use 1-speed direct drive (Automatic)
    final fuelAndModel =
        '${vehicle['fuelType'] ?? ''} ${vehicle['VehicleFuelType'] ?? ''} ${vehicle['model'] ?? ''} ${vehicle['title'] ?? ''}'
            .toLowerCase();
    if (RegExp(
          r'\belectric\b|\bbev\b|\bmach[\s-]*e\b|\bf[\s-]*150\s+lightning\b|\bequinox\s+ev\b|\bblazer\s+ev\b|\bsilverado\s+ev\b|\bioniq\s*[569]\b|\bev[69]\b',
          caseSensitive: false,
        ).hasMatch(fuelAndModel) &&
        !RegExp(r'hybrid|phev|gas', caseSensitive: false)
            .hasMatch(fuelAndModel)) {
      return 'Automatic';
    }

    final hl = (vehicle['highlights'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .join(' ');
    final textHay =
        '${vehicle['title'] ?? ''} $hl ${vehicle['fullCommentsSearchText'] ?? vehicle['commentsSummary'] ?? ''}'
            .trim();
    if (textHay.isEmpty) return '';

    final strippedHay = textHay.replaceAll(
      RegExp(
        r"\b(?:auto[\s-]*shift\s+manual|automatic\s*w/?\s*manual(?:\s+shift)?|manual\s+shift\s+mode|owner'?s\s+manual|owners\s+manual|service\s+manual|manual\s+(?:tilt|telescop\w*|fold\w*|mirror\w*|seat\w*|lumbar|window\w*|lock\w*|climate|air|a/c|liftgate|tailgate|sliding|sunshade|regen\w*|mode|leveling))\b",
        caseSensitive: false,
      ),
      ' ',
    );

    if (RegExp(
      r'\b(?:[4567][\s-]*speed\s+manual|[4567][\s-]*spd\s+manual|manual\s+transmission|manual\s+trans\b|\btremec\b|\bgetrag\b|\bstick\s*shift\b|\bm/t\b)',
      caseSensitive: false,
    ).hasMatch(strippedHay)) {
      return 'Manual';
    }

    if (RegExp(
      r'\b(?:\d{1,2}[\s-]*speed\s+(?:shiftable\s+|electronic\s+)?auto(?:matic)?|auto[\s-]*shift\s+manual|automatic\s*w/?\s*manual|automatic\s+transmission|\be?cvt\b|continuously\s+variable|torqshift|selectshift|1[\s-]*speed\s+direct[\s-]*drive)',
      caseSensitive: false,
    ).hasMatch(textHay)) {
      return 'Automatic';
    }

    return '';
  }

  static bool doesVehicleMatchTransmission(
    String targetTransmission,
    Map<String, dynamic> vehicle,
  ) {
    final normTarget = normalizeTransmissionSpec(targetTransmission);
    if (normTarget == 'Any') return true;
    final vehClass = classifyVehicleTransmission(vehicle);
    if (normTarget == 'Manual') {
      return vehClass == 'Manual';
    }
    if (normTarget == 'Automatic') {
      if (vehClass == 'Manual') return false;
      if (vehClass == 'Automatic') return true;
      // Models never produced with a manual transmission in modern North American trims
      final makeModel =
          '${vehicle['make'] ?? ''} ${vehicle['model'] ?? ''} ${vehicle['title'] ?? ''}'
              .toLowerCase();
      if (RegExp(
        r'\b(?:lincoln|nautilus|aviator|navigator|corsair|f[\s-]*150|f[\s-]*250|f[\s-]*350|f[\s-]*450|expedition|explorer|escape|edge|maverick|bronco\s+sport|equinox|tahoe|suburban|traverse|silverado|sierra|yukon|telluride|palisade|sorento|sportage|tucson|santa\s+fe|rogue|murano|pathfinder|armada|highlander|rav4|sienna|pilot|cr[\s-]*v|odyssey|passport|ridgeline|cx[\s-]*(?:30|5|50|70|90))\b',
        caseSensitive: false,
      ).hasMatch(makeModel)) {
        return true;
      }
      return false;
    }
    return true;
  }

  static const List<String> vehicleTypeValues = ['Car', 'SUV', 'Truck', 'Van'];

  static String normalizeVehicleTypeSpec(Object? raw) {
    final s = (raw?.toString() ?? '').trim().toLowerCase();
    if (s.isEmpty ||
        s == 'any' ||
        s == 'all' ||
        s == 'any type' ||
        s == 'any vehicle type') {
      return 'Any';
    }
    if (RegExp(
      r'^(?:car|cars|sedan|sedans|coupe|coupes|hatchback|hatchbacks|convertible|convertibles|wagon|wagons|sportback|fastback|roadster|passenger\s+car|sports\s+car)$',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Car';
    }
    if (RegExp(
      r'^(?:suv|suvs|cuv|cuvs|crossover|crossovers|sport\s+utility(?:\s+vehicle)?)$',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'SUV';
    }
    if (RegExp(
      r'^(?:truck|trucks|pickup|pickups|pick[\s-]*up|pickup\s+trucks?)$',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Truck';
    }
    if (RegExp(
      r'^(?:van|vans|minivan|minivans|mini[\s-]*vans?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|commercial\s+vans?)$',
      caseSensitive: false,
    ).hasMatch(s)) {
      return 'Van';
    }
    return 'Any';
  }

  static String vehicleTypeToCosmosBodyTypeQuery(Object? rawType) {
    final norm = normalizeVehicleTypeSpec(rawType);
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

  static final RegExp _vanModelRegex = RegExp(
    r'\b(?:e[\s-]*transit|transit(?:\s+connect|\s+cargo|\s+crew|\s+passenger|\s+wagon)?|econoline|e[\s-]*150|e[\s-]*250|e[\s-]*350|e[\s-]*450|windstar|freestar|aerostar|savana|express|astro|uplander|venture|odyssey|sienna|pacifica|voyager|town\s*(?:&|and)\s*country|grand\s+caravan|caravan|carnival|sedona|sprinter|metris|promaster(?:\s+city)?|nv\s*1500|nv\s*2500|nv\s*3500|nv200|quest|id\.?\s*buzz)\b',
    caseSensitive: false,
  );

  static final RegExp _truckModelRegex = RegExp(
    r'\b(?:f[\s-]*150|f[\s-]*250|f[\s-]*350|f[\s-]*450|f[\s-]*550|f[\s-]*600|f[\s-]*650|f[\s-]*750|super\s*duty|maverick|ranger|sport\s+trac|silverado|colorado|avalanche|s[\s-]*10|sierra|canyon|hummer\s+ev\s+pickup|ram\s*(?:1500|2500|3500|4500|5500|pickup|trx|rho)|dakota|gladiator|santa\s+cruz|tacoma|tundra|frontier|titan|ridgeline|cybertruck|r1t|b[\s-]*2300|b[\s-]*3000|b[\s-]*4000)\b',
    caseSensitive: false,
  );

  static final RegExp _suvModelRegex = RegExp(
    r'\b(?:mach[\s-]*e|corolla\s+cross|ecosport|escape|bronco(?:\s+sport)?|edge|explorer|expedition|flex|freestyle|excursion|corsair|nautilus|aviator|navigator|mkc|mkx|mkt|trax|trailblazer|equinox|blazer|traverse|tahoe|suburban|captiva|tracker|encore(?:\s+gx)?|envista|envision|enclave|terranza|terrain|acadia|yukon|hummer\s+ev\s+suv|venue|kona|tucson|santa\s+fe|palisade|ioniq\s*[59]|nexo|cx[\s-]*3|cx[\s-]*30|cx[\s-]*5|cx[\s-]*50|cx[\s-]*7|cx[\s-]*70|cx[\s-]*9|cx[\s-]*90|mx[\s-]*30|tribute|kicks|rogue(?:\s+sport)?|murano|pathfinder|armada|ariya|xterra|juke|wrangler|cherokee|grand\s+cherokee|compass|renegade|patriot|liberty|commander|wagoneer|grand\s+wagoneer|durango|hornet|journey|nitro|rav4|highlander|grand\s+highlander|4runner|sequoia|venza|land\s+cruiser|bz4x|c[\s-]*hr|fj\s+cruiser|hr[\s-]*v|cr[\s-]*v|passport|pilot|prologue|crosstour|element|soul|seltos|sportage|sorento|telluride|niro|ev6|ev9|crosstrek|forester|outback|ascent|solterra|taos|tiguan|atlas(?:\s+cross\s+sport)?|id\.?\s*4|gv60|gv70|gv80|xt4|xt5|xt6|escalade|lyriq|optiq|vistiq|rdx|mdx|zdx|adx|ux\s*\d*|nx\s*\d*|rx\s*\d*|gx\s*\d*|tx\s*\d*|lx\s*\d*|rz\s*\d*|qx30|qx50|qx55|qx60|qx80|x1|x2|x3|x4|x5|x6|x7|ix|gla|glb|glc|gle|gls|eqb|eqe\s+suv|eqs\s+suv|g[\s-]*550|g[\s-]*63|q3|q4|q5|q7|q8|sq5|sq7|sq8|xc40|xc60|xc90|ex30|ex90|macan|cayenne|range\s+rover|defender|discovery|velar|evoque|f[\s-]*pace|e[\s-]*pace|i[\s-]*pace|r1s|model\s+[xy])\b',
    caseSensitive: false,
  );

  static final RegExp _carModelRegex = RegExp(
    r'\b(?:mustang|fusion|focus|fiesta|taurus|crown\s+victoria|five\s+hundred|ford\s+gt|mkz|continental|town\s+car|zephyr|malibu|impala|camaro|corvette|cruze|sonic|spark|bolt\s+ev|volt|cobalt|aveo|monte\s+carlo|cavalier|elantra|sonata|accent|veloster|ioniq\s*6|azera|genesis\s+coupe|tiburon|mazda\s*3|mazda3|mazda\s*6|mazda6|mazda\s*2|mazda2|mx[\s-]*5|miata|rx[\s-]*8|versa|sentra|altima|maxima|leaf|350z|370z|gt[\s-]*r|charger|challenger|chrysler\s+300|dart|avenger|caliber|neon|viper|chrysler\s+200|sebring|pt\s+cruiser|corolla|camry|prius|crown|avalon|yaris|gr86|supra|mirai|celica|solara|civic|accord|insight|fit|prelude|s2000|cr[\s-]*z|forte|k4|k5|optima|rio|stinger|cadenza|k900|impreza|legacy|wrx|brz|jetta|passat|golf|gti|arteon|beetle|cc|eos|g70|g80|g90|ct4|ct5|ct6|ats|cts|xts|integra|tlx|ilx|tsx|rsx|is\s*\d+|es\s*\d+|gs\s*\d+|ls\s*\d+|rc\s*\d+|lc\s*\d+|q50|q60|g35|g37|model\s+[3s]|taycan|panamera|911|718|boxster|cayman)\b',
    caseSensitive: false,
  );

  static String classifyVehicleType(Map<String, dynamic> vehicle) {
    final bodyRaw =
        '${vehicle['bodyType'] ?? ''} ${vehicle['bodyStyle'] ?? ''}'.trim();
    final modelText =
        '${vehicle['make'] ?? ''} ${vehicle['model'] ?? ''} ${vehicle['title'] ?? ''} ${vehicle['trim'] ?? ''}'
            .trim();

    // 1. Explicit DMS BodyType / BodyStyle keywords (ignoring 1-char codes like "C")
    if (RegExp(
      r'\b(?:minivan|mini[\s-]*van|cargo\s+van|passenger\s+van|work\s+van|van)\b',
      caseSensitive: false,
    ).hasMatch(bodyRaw)) {
      return 'Van';
    }
    if (RegExp(
      r'\b(?:truck|pickup|pick[\s-]*up|crew\s+cab|super\s*crew|super\s*cab|regular\s+cab|extended\s+cab|double\s+cab|quad\s+cab|mega\s+cab|king\s+cab|chassis\s+cab|cutaway)\b',
      caseSensitive: false,
    ).hasMatch(bodyRaw)) {
      return 'Truck';
    }
    if (RegExp(
      r'\b(?:suv|sport\s+utility|crossover|cuv)\b',
      caseSensitive: false,
    ).hasMatch(bodyRaw)) {
      return 'SUV';
    }
    if (RegExp(
      r'\b(?:sedan|coupe|hatchback|convertible|cabriolet|roadster|fastback|sportback|liftback|notchback|hardtop|saloon|passenger\s+car)\b',
      caseSensitive: false,
    ).hasMatch(bodyRaw)) {
      return 'Car';
    }

    // 2. Bed length / Cab style structural truck signals
    if ((vehicle['bedLength']?.toString() ?? '').trim().isNotEmpty ||
        (vehicle['cabStyle']?.toString() ?? '').trim().isNotEmpty) {
      return 'Truck';
    }

    // 3. Model-level ground truth (covers in-transit units with blank/1-char DMS BodyType & stored matches)
    if (_vanModelRegex.hasMatch(modelText)) return 'Van';
    if (_truckModelRegex.hasMatch(modelText)) return 'Truck';
    if (_suvModelRegex.hasMatch(modelText)) return 'SUV';
    if (_carModelRegex.hasMatch(modelText)) return 'Car';

    // 4. Secondary title/comments keywords & wagon fallback
    final fullText = '$modelText $bodyRaw';
    if (RegExp(r'\b(?:cargo\s+van|passenger\s+van|minivan)\b',
            caseSensitive: false)
        .hasMatch(fullText)) {
      return 'Van';
    }
    if (RegExp(
            r'\b(?:pickup|crew\s+cab|supercrew|supercab|regular\s+cab)\b',
            caseSensitive: false)
        .hasMatch(fullText)) {
      return 'Truck';
    }
    if (RegExp(r'\b(?:sport\s+utility|crossover|\bsuv\b)\b',
            caseSensitive: false)
        .hasMatch(fullText)) {
      return 'SUV';
    }
    if (RegExp(r'\b(?:sedan|coupe|hatchback|convertible|wagon)\b',
            caseSensitive: false)
        .hasMatch(fullText)) {
      return 'Car';
    }

    return '';
  }

  static bool doesVehicleMatchVehicleType(
    Object? targetVehicleType,
    Map<String, dynamic> vehicle,
  ) {
    final normTarget = normalizeVehicleTypeSpec(targetVehicleType);
    if (normTarget == 'Any') return true;
    final classified = classifyVehicleType(vehicle);
    if (classified.isEmpty) return false;
    return classified == normTarget;
  }

  static String extractVehicleTypeFromText(
    String text, {
    String resolvedMake = '',
    String resolvedModel = '',
  }) {
    final s = text.trim();
    if (s.isEmpty) return '';

    final matchedTypes = <String>{};

    if (RegExp(
      r'\b(?:minivans?|mini[\s-]*vans?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|commercial\s+vans?|sprinter\s+vans?|vans?)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      matchedTypes.add('Van');
    }
    if (RegExp(
      r'\b(?:pickup\s+trucks?|pickups?|pick[\s-]*ups?|trucks?)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      matchedTypes.add('Truck');
    }
    if (RegExp(
      r'\b(?:suvs?|cuvs?|crossovers?|sport\s+utility(?:\s+vehicles?)?)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      matchedTypes.add('SUV');
    }
    if (RegExp(
      r'\b(?:sedans?|coupes?|hatchbacks?|convertibles?|sportbacks?|fastbacks?|roadsters?|station\s+wagons?|wagons?)\b',
      caseSensitive: false,
    ).hasMatch(s)) {
      matchedTypes.add('Car');
    } else if (RegExp(
      r'\bcars?\b(?!\s*(?:play\b|fax\b|seat\b|seats\b|wash\b))',
      caseSensitive: false,
    ).hasMatch(s)) {
      final modelType = resolvedModel.trim().isNotEmpty
          ? classifyVehicleType({'make': resolvedMake, 'model': resolvedModel})
          : '';
      if (modelType.isEmpty || modelType == 'Car') {
        matchedTypes.add('Car');
      }
    }

    if (matchedTypes.length == 1) {
      return matchedTypes.first;
    }
    return '';
  }

  static const Set<String> _nlQueryStopwords = {
    'a', 'an', 'the', 'and', 'or', 'with', 'without', 'in', 'on', 'at', 'for',
    'to', 'of', 'by', 'from', 'under', 'over', 'below', 'above', 'between',
    'around', 'about', 'less', 'more', 'than', 'up', 'max', 'min', 'maximum',
    'minimum', 'price', 'priced', 'budget', 'miles', 'mileage', 'mi', 'only',
    'any', 'all', 'looking', 'want', 'wants', 'need', 'needs', 'search', 'find',
    'show', 'me', 'vehicle', 'vehicles', 'auto', 'autos', 'preston',
    'inventory', 'stock', 'available', 'edition', 'package', 'pkg', 'trim',
    'model', 'year', 'years', 'newer', 'older', 'least', 'starting',
  };

  /// Extracts any meaningful non-stopword query tokens from [rawNotes] that were
  /// not already captured as structured fields (`make`, `model`, `trim`, `year`,
  /// `price`, `mileage`, `drivetrain`, `transmission`, `vehicleType`, `color`,
  /// `bedLength`, `cabStyle`, `doors`, `engineSpec`, `condition`, `packages`, `location`).
  static List<String> extractUnmatchedQueryKeywords(
    String rawNotes, [
    Map<String, dynamic>? parsedSpec,
  ]) {
    final s = rawNotes.trim();
    if (s.isEmpty) return const [];
    final spec = parsedSpec ?? parseCriteriaMap({'notes': s});
    final strictText = splitClauses(s)
        .where((c) => !isPreferenceClause(c))
        .join(' ');
    var working = strictText.toLowerCase();

    working = working
        .replaceAll(
          RegExp(
            r'(?:between\s+|from\s+)?(?:\$\s*)?\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\s*(?:to|and|through|thru|[-–—])\s*(?:\$\s*)?\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)?\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'(?:\b(?:under|below|over|above|max|min|maximum|minimum|up\s+to|less\s+than|more\s+than|no\s+more\s+than|around|budget(?:\s+of)?|at\s+least|starting\s+(?:at|from)|priced?\s+from)\s*)?(?:\$\s*)?\d+(?:,\d{3})*(?:\.\d+)?\s*(?:k|thousand)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\$\s*\d+(?:,\d{3})*(?:\.\d+)?\s*\+?', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'(?:under|below|less\s+than|max|up\s+to|<=?)?\s*\d{1,3}(?:,\d{3})*\s*k?\s*(?:miles?|mi\.?)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b20[0-3]\d\s*(?:[-–—]|to|through|thru)\s*20[0-3]\d\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\b(?:199\d|20[0-3]\d)\+?\b', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(
            r"\b(?:\d(?:\.\d+)?|\d[\s-]*[13]\/[24])\s*(?:ft\.?|foot|feet|')\s*(?:pickup\s*)?(?:bed|box)?\b",
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(r'\b(?:short|long)\s+(?:pickup\s+)?(?:bed|box)\b',
              caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(r'\b[2345][\s-]*(?:doors?|dr)\b', caseSensitive: false),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:regular\s+cab|reg\s+cab|single\s+cab|super\s*cab|extended\s+cab|super\s*crew|crew\s+cab|quad\s+cab|mega\s+cab|double\s+cab|king\s+cab)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:certified\s+pre-?owned|pre-?owned|certified|cpo|used|new)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:all[\s-]wheel[\s-]drive|four[\s-]wheel[\s-]drive|4[\s-]wheel[\s-]drive|front[\s-]wheel[\s-]drive|rear[\s-]wheel[\s-]drive|4wd|4x4|awd|fwd|rwd|2wd|4x2)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:automatic\s+transmission|manual\s+transmission|stick\s*shift|automatic|manual|e?cvt)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(
          RegExp(
            r'\b(?:sport\s+utility(?:\s+vehicles?)?|pickup\s+trucks?|cargo\s+vans?|passenger\s+vans?|work\s+vans?|commercial\s+vans?|minivans?|mini[\s-]*vans?|pickups?|pick[\s-]*ups?|trucks?|suvs?|cuvs?|crossovers?|vans?|sedans?|coupes?|hatchbacks?|convertibles?|wagons?|cars?)\b',
            caseSensitive: false,
          ),
          ' ',
        );

    final engineSpec = (spec['engineSpec']?.toString() ?? '').trim();
    if (engineSpec.isNotEmpty) {
      working = working.replaceAll(
        RegExp(
          r'\b(?:plug[\s-]*in\s+hybrid|phev|power\s*boost|ecoboost|power\s*stroke|duramax|cummins|hybrid|diesel|v8|v6|\d\.\d\s*l?)\b',
          caseSensitive: false,
        ),
        ' ',
      );
    }

    for (final loc in locationKeywords) {
      working = working.replaceAll(loc.toLowerCase(), ' ');
    }
    for (final rule in _strictPackageRules) {
      working = working.replaceAll(rule.regex, ' ');
    }

    final colors =
        parseExteriorColors(spec['exteriorColors'] ?? spec['exteriorColor']);
    if (colors.isNotEmpty) {
      for (final sc in _specificColors) {
        working = working.replaceAll(sc, ' ');
      }
      for (final bc in _basicColors) {
        working = working.replaceAll(
          RegExp('\\b$bc\\b', caseSensitive: false),
          ' ',
        );
      }
    }

    void blankPhrase(String? phrase) {
      final p = (phrase ?? '').trim().toLowerCase();
      if (p.isEmpty) return;
      final escaped = RegExp.escape(p)
          .replaceAll(RegExp(r'[\s\\-]+'), r'[\s+-]*');
      working = working.replaceAll(
        RegExp('\\b$escaped\\b', caseSensitive: false),
        ' ',
      );
    }

    final make = (spec['make']?.toString() ?? '').trim();
    final model = (spec['model']?.toString() ?? '').trim();
    final trim = (spec['trim']?.toString() ?? '').trim();
    if (make.isNotEmpty) {
      blankPhrase(make);
      final aliases = knownMakes[make] ?? const [];
      for (final a in aliases) {
        blankPhrase(a);
      }
    }
    if (model.isNotEmpty) blankPhrase(model);
    if (trim.isNotEmpty) blankPhrase(trim);

    final seen = <String>{};
    final out = <String>[];
    for (final rawTok in working.split(RegExp(r'[^a-z0-9-]+'))) {
      final tok = rawTok.replaceAll(RegExp(r'^-+|-+$'), '').toLowerCase();
      if (tok.length < 2) continue;
      if (_nlQueryStopwords.contains(tok)) continue;
      if (RegExp(r'^\d+$').hasMatch(tok)) continue;
      if (seen.add(tok)) out.add(tok);
    }
    return out;
  }

  static bool doesVehicleMatchResidualKeywords(
    List<String> keywords,
    Map<String, dynamic> vehicle,
  ) {
    if (keywords.isEmpty) return true;
    final hl = (vehicle['highlights'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .join(' ');
    final hay = [
      vehicle['title'] ?? '',
      vehicle['make'] ?? '',
      vehicle['model'] ?? '',
      vehicle['trim'] ?? '',
      vehicle['bodyStyle'] ?? '',
      vehicle['bodyType'] ?? '',
      vehicle['exteriorColor'] ?? '',
      vehicle['interiorColor'] ?? '',
      vehicle['engine'] ?? '',
      vehicle['fuelType'] ?? '',
      vehicle['drivetrain'] ?? '',
      vehicle['transmission'] ?? '',
      vehicle['location'] ?? '',
      vehicle['vin'] ?? '',
      vehicle['stockNumber'] ?? '',
      hl,
      vehicle['fullCommentsSearchText'] ?? '',
      vehicle['commentsSummary'] ?? '',
    ].join(' ').toLowerCase();
    final compactHay = _compactAlnum(hay);

    for (final kw in keywords) {
      final clean = kw.trim().toLowerCase();
      if (clean.isEmpty) continue;
      if (hay.contains(clean)) continue;
      final compactKw = _compactAlnum(clean);
      if (compactKw.length >= 3 && compactHay.contains(compactKw)) continue;
      return false;
    }
    return true;
  }

  /// Builds live preview chips for Page 5's Natural-Language Search field,
  /// combining structured `buildPreviewChips` with any residual keyword tokens.
  static List<String> buildNaturalLanguageSearchPreviewChips(String rawQuery) {
    final s = rawQuery.trim();
    if (s.isEmpty) return const [];
    final rawMap = <String, dynamic>{'notes': s};
    final chips = List<String>.from(buildPreviewChips(rawMap));
    final spec = parseCriteriaMap(rawMap);
    final locHints = (spec['locationHints'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty);
    for (final loc in locHints) {
      final titleLoc = loc
          .split(' ')
          .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
          .join(' ');
      chips.add('Location: $titleLoc');
    }
    final residual = extractUnmatchedQueryKeywords(s, spec);
    for (final kw in residual) {
      chips.add('Keyword: $kw');
    }
    return chips;
  }
}
