// Curated nutrition reference: common foods (USDA FoodData Central standard servings) and popular US branded
// snacks, fast food and drinks (the maker's published label / menu values). One row per standard serving.
// These are reference values, not guesses: the estimator scales them to what the user said and marks every logged
// value as an estimate with this source and the serving it assumed, so the user can check and edit it.
//
// Row: [aliases ("|"-separated, lowercase), display name, brand ("" = generic), serving label, grams (0 = n/a),
//       kcal, protein g, carbs g, fat g, fiber g, sugar g, sodium mg, options]
// Options: ml = volume of the serving (drinks), size = the size word this row is for (small / medium / large / ...),
// def = the size used when none is said, count = pieces in the serving, piece = "a X" means one piece (an Oreo),
// derived = built from the chain's component values (e.g. a latte plus 4 pumps of syrup), conf = confidence override.

export type RefOpts = {
  ml?: number;
  size?: string;
  def?: boolean;
  count?: number;
  piece?: boolean;
  derived?: boolean;
  conf?: "high" | "medium" | "low";
};
export type RefRow = [string, string, string, string, number, number, number, number, number, number, number, number, RefOpts?];

const D = { def: true } as const;

export const FOOD_ROWS: RefRow[] = [
  // ---- Candy (US full-size bars, label values) ----
  ["hersheys cookies n creme|hersheys cookies and cream|hersheys cookies and creme|cookies n creme bar|cookies and cream bar|cookies and creme bar|cookies n creme", "Hershey's Cookies 'n' Creme bar", "Hershey's", "1 bar (1.55 oz, 43 g)", 43, 220, 2, 28, 11, 0, 22, 110],
  ["hersheys milk chocolate|hersheys bar|hersheys chocolate bar|hersheys|milk chocolate bar", "Hershey's Milk Chocolate bar", "Hershey's", "1 bar (1.55 oz, 43 g)", 43, 210, 3, 26, 13, 1, 24, 35],
  ["hersheys almond|hersheys with almonds", "Hershey's Milk Chocolate with Almonds", "Hershey's", "1 bar (1.45 oz, 41 g)", 41, 210, 4, 21, 14, 2, 19, 25],
  ["hersheys kisses|kisses", "Hershey's Kisses", "Hershey's", "9 pieces (41 g)", 41, 200, 3, 25, 12, 1, 23, 35, { count: 9, piece: true }],
  ["reeses|reeses cups|reeses peanut butter cups|peanut butter cups", "Reese's Peanut Butter Cups", "Reese's", "1 pack, 2 cups (1.5 oz, 42 g)", 42, 210, 5, 24, 13, 2, 22, 150, { count: 2 }],
  ["reeses pieces", "Reese's Pieces", "Reese's", "1 pack (1.53 oz, 43 g)", 43, 210, 5, 26, 10, 1, 21, 70],
  ["kit kat|kitkat", "Kit Kat", "Kit Kat", "1 bar (1.5 oz, 42 g)", 42, 210, 3, 27, 11, 1, 21, 30],
  ["snickers", "Snickers bar", "Snickers", "1 bar (1.86 oz, 52.7 g)", 52.7, 250, 4, 33, 12, 1, 27, 120],
  ["twix", "Twix", "Twix", "1 pack, 2 bars (1.79 oz, 50.7 g)", 50.7, 250, 2, 34, 12, 1, 24, 100],
  ["m and ms|m&ms|mms|plain m and ms|milk chocolate m and ms", "M&M's Milk Chocolate", "M&M's", "1 pack (1.69 oz, 48 g)", 48, 240, 2, 34, 10, 1, 31, 30],
  ["peanut m and ms|peanut m&ms|peanut mms", "M&M's Peanut", "M&M's", "1 pack (1.74 oz, 49 g)", 49, 250, 5, 30, 13, 2, 25, 25],
  ["milky way", "Milky Way bar", "Milky Way", "1 bar (1.84 oz, 52 g)", 52, 240, 2, 37, 9, 1, 31, 75],
  ["3 musketeers|three musketeers", "3 Musketeers bar", "3 Musketeers", "1 bar (1.92 oz, 54 g)", 54, 240, 1, 42, 7, 1, 36, 110],
  ["butterfinger", "Butterfinger bar", "Butterfinger", "1 bar (1.9 oz, 54 g)", 54, 250, 3, 37, 10, 1, 24, 105, { conf: "medium" }],
  ["almond joy", "Almond Joy", "Almond Joy", "1 pack (1.61 oz, 45 g)", 45, 220, 2, 26, 13, 2, 20, 50],
  ["york peppermint pattie|peppermint pattie", "York Peppermint Pattie", "York", "1 pattie (1.4 oz, 39 g)", 39, 140, 1, 30, 2.5, 1, 27, 10],
  ["skittles", "Skittles Original", "Skittles", "1 pack (2.17 oz, 61.5 g)", 61.5, 250, 0, 56, 2.5, 0, 47, 10],
  ["starburst", "Starburst Original", "Starburst", "1 pack (2.07 oz, 58.7 g)", 58.7, 240, 0, 48, 5, 0, 33, 0],
  ["sour patch kids|sour patch", "Sour Patch Kids", "Sour Patch Kids", "1 pack (2 oz, 57 g)", 57, 210, 0, 51, 0, 0, 36, 45],
  ["dark chocolate", "Dark chocolate (70-85%)", "", "1 oz (28 g)", 28, 170, 2.2, 13, 12, 3, 7, 6],

  // ---- Chips and salty snacks (single-serve 1 oz bags unless noted, label values) ----
  ["lays|lays classic|lays original|potato chips|chips", "Lay's Classic potato chips", "Lay's", "1 bag (1 oz, 28 g)", 28, 160, 2, 15, 10, 1, 0, 170],
  ["lays barbecue|barbecue lays|barbecue chips|barbecue potato chips", "Lay's Barbecue potato chips", "Lay's", "1 bag (1 oz, 28 g)", 28, 150, 2, 15, 9, 1, 2, 200],
  ["lays sour cream and onion|sour cream and onion chips", "Lay's Sour Cream & Onion", "Lay's", "1 bag (1 oz, 28 g)", 28, 160, 2, 15, 10, 1, 1, 190],
  ["lays salt and vinegar|salt and vinegar chips", "Lay's Salt & Vinegar", "Lay's", "1 bag (1 oz, 28 g)", 28, 160, 2, 15, 10, 1, 0, 230],
  ["baked lays", "Baked Lay's Original", "Lay's", "1 bag (1 oz, 28 g)", 28, 120, 2, 22, 3.5, 1.5, 2, 180],
  ["doritos|doritos nacho cheese|nacho cheese doritos", "Doritos Nacho Cheese", "Doritos", "1 bag (1 oz, 28 g)", 28, 150, 2, 17, 8, 1, 1, 170],
  ["doritos cool ranch|cool ranch doritos|cool ranch", "Doritos Cool Ranch", "Doritos", "1 bag (1 oz, 28 g)", 28, 150, 2, 18, 8, 1, 1, 180],
  ["cheetos|cheetos crunchy", "Cheetos Crunchy", "Cheetos", "1 bag (1 oz, 28 g)", 28, 160, 2, 13, 10, 1, 1, 250],
  ["flamin hot cheetos|hot cheetos|flaming hot cheetos", "Flamin' Hot Cheetos", "Cheetos", "1 bag (1 oz, 28 g)", 28, 170, 2, 15, 11, 1, 0, 250],
  ["cheetos puffs|puffs", "Cheetos Puffs", "Cheetos", "1 bag (1 oz, 28 g)", 28, 160, 2, 15, 10, 0, 1, 290],
  ["fritos", "Fritos Original", "Fritos", "1 bag (1 oz, 28 g)", 28, 160, 2, 16, 10, 1, 0, 170],
  ["funyuns", "Funyuns", "Funyuns", "1 bag (1 oz, 28 g)", 28, 140, 2, 18, 7, 0, 1, 270],
  ["ruffles", "Ruffles Original", "Ruffles", "1 bag (1 oz, 28 g)", 28, 160, 2, 14, 10, 1, 0, 160],
  ["pringles", "Pringles Original", "Pringles", "about 16 crisps (28 g)", 28, 150, 1, 15, 9, 1, 0, 150],
  ["sunchips|sun chips", "SunChips Original", "SunChips", "1 bag (1 oz, 28 g)", 28, 140, 2, 19, 6, 2, 2, 110],
  ["kettle chips|miss vickies|kettle brand", "Kettle-cooked potato chips", "", "1 bag (1 oz, 28 g)", 28, 150, 2, 16, 9, 1, 0, 115],
  ["takis|takis fuego", "Takis Fuego", "Takis", "1 oz (28 g, about 12 pieces)", 28, 150, 2, 17, 8, 1, 0, 420],
  ["smartfood|white cheddar popcorn", "Smartfood White Cheddar popcorn", "Smartfood", "1 bag (1 oz, 28 g)", 28, 160, 3, 14, 10, 1, 1, 260],
  ["popcorn|air popped popcorn", "Popcorn, air-popped", "", "3 cups (24 g)", 24, 93, 3, 18.6, 1.1, 3.6, 0.2, 2],
  ["pretzels|rold gold", "Pretzels", "", "1 oz (28 g)", 28, 110, 3, 23, 1, 1, 1, 420],
  ["goldfish", "Goldfish Cheddar crackers", "Goldfish", "55 pieces (30 g)", 30, 140, 3, 20, 5, 1, 0, 230],
  ["cheez its|cheezits|cheez it", "Cheez-It Original", "Cheez-It", "27 crackers (30 g)", 30, 150, 3, 17, 8, 1, 0, 230],
  ["ritz|ritz crackers", "Ritz crackers", "Ritz", "5 crackers (16 g)", 16, 80, 1, 10, 4.5, 0, 1, 130, { count: 5, piece: true }],
  ["tortilla chips|tostitos", "Tortilla chips", "", "1 oz (28 g, about 10 chips)", 28, 140, 2, 19, 7, 1, 0, 115],
  ["chips and salsa", "Tortilla chips with salsa", "", "1 oz chips + 2 tbsp salsa", 58, 150, 2, 21, 7, 1.5, 1, 315],
  ["beef jerky|jerky|jack links", "Beef jerky", "", "1 oz (28 g)", 28, 80, 11, 6, 1, 0, 5, 590],
  ["almonds", "Almonds", "", "1 oz (28 g, about 23)", 28, 164, 6, 6.1, 14.2, 3.5, 1.2, 0],
  ["peanuts|planters peanuts|salted peanuts", "Peanuts, dry roasted", "", "1 oz (28 g)", 28, 166, 6.7, 6.1, 14, 2.3, 1.2, 120],
  ["cashews", "Cashews", "", "1 oz (28 g)", 28, 157, 5.2, 8.6, 12.4, 0.9, 1.7, 3],
  ["trail mix", "Trail mix", "", "1/4 cup (38 g)", 38, 180, 5, 17, 11, 2, 12, 60, { conf: "medium" }],

  // ---- Cookies, pastries, sweets ----
  ["oreo|oreos", "Oreo cookies", "Oreo", "3 cookies (34 g)", 34, 160, 1, 25, 7, 1, 14, 135, { count: 3, piece: true }],
  ["chips ahoy", "Chips Ahoy! cookies", "Chips Ahoy!", "3 cookies (33 g)", 33, 160, 2, 22, 8, 1, 11, 105, { count: 3, piece: true }],
  ["chocolate chip cookie|cookie|cookies", "Chocolate chip cookie", "", "1 medium cookie (30 g)", 30, 140, 1.6, 19, 7, 0.6, 11, 95, { count: 1, piece: true, conf: "medium" }],
  ["pop tart|pop tarts|poptart|poptarts", "Pop-Tarts Frosted Strawberry", "Pop-Tarts", "2 pastries (96 g)", 96, 370, 4, 70, 9, 1, 30, 340, { count: 2, piece: true }],
  ["oatmeal creme pie|oatmeal cream pie", "Little Debbie Oatmeal Creme Pie", "Little Debbie", "1 pie (38 g)", 38, 170, 1, 26, 7, 1, 17, 120, { count: 1, piece: true }],
  ["twinkie|twinkies", "Hostess Twinkie", "Hostess", "1 cake (38.5 g)", 38.5, 135, 1, 23, 4, 0, 16, 105, { count: 1, piece: true }],
  ["rice krispies treat", "Rice Krispies Treat", "Kellogg's", "1 bar (22 g)", 22, 90, 1, 17, 2.5, 0, 8, 105, { count: 1, piece: true }],
  ["uncrustables", "Smucker's Uncrustables PB&J", "Smucker's", "1 sandwich (58 g)", 58, 210, 6, 26, 9, 2, 9, 220, { count: 1, piece: true }],
  ["brownie", "Brownie", "", "1 square (2 in, 56 g)", 56, 227, 2.7, 36, 9, 1.2, 20.5, 175, { conf: "medium" }],
  ["donut|doughnut|glazed donut|krispy kreme", "Glazed donut (Krispy Kreme Original)", "", "1 donut (49 g)", 49, 190, 3, 22, 11, 0, 10, 85, { count: 1, piece: true }],
  ["dunkin donut|dunkin glazed donut|dunkin glazed", "Dunkin' Glazed Donut", "Dunkin'", "1 donut", 0, 240, 3, 29, 13, 1, 12, 270, { count: 1, piece: true, conf: "medium" }],
  ["muffin|blueberry muffin", "Blueberry muffin", "", "1 medium (113 g)", 113, 400, 5.6, 58, 16, 1.6, 31, 380, { conf: "medium" }],
  ["croissant", "Butter croissant", "", "1 medium (57 g)", 57, 231, 4.7, 26, 12, 1.5, 6.4, 424],
  ["cinnabon|cinnamon roll", "Cinnabon Classic Roll", "Cinnabon", "1 roll", 0, 880, 13, 127, 37, 3, 59, 830],
  ["ice cream|vanilla ice cream", "Vanilla ice cream", "", "1/2 cup (66 g)", 66, 137, 2.3, 15.6, 7.3, 0.5, 14, 53],
  ["ben and jerrys|ben and jerry", "Ben & Jerry's ice cream (Cookie Dough)", "Ben & Jerry's", "2/3 cup (1/3 pint)", 0, 370, 5, 43, 20, 0, 34, 80, { conf: "medium" }],

  // ---- Bars and shakes ----
  ["quest bar|quest protein bar", "Quest protein bar", "Quest", "1 bar (60 g)", 60, 200, 21, 22, 8, 14, 1, 230],
  ["rxbar|rx bar", "RXBAR", "RXBAR", "1 bar (52 g)", 52, 210, 12, 23, 9, 5, 13, 260],
  ["clif bar|cliff bar", "Clif Bar", "Clif", "1 bar (68 g)", 68, 250, 10, 45, 5, 4, 17, 150],
  ["nature valley|granola bar", "Nature Valley Oats 'n Honey bars", "Nature Valley", "1 pack, 2 bars (42 g)", 42, 190, 4, 29, 7, 2, 11, 180],
  ["kind bar", "KIND Dark Chocolate Nuts & Sea Salt", "KIND", "1 bar (40 g)", 40, 200, 6, 16, 15, 7, 5, 140],
  ["protein bar", "Protein bar", "", "1 bar (60 g)", 60, 200, 20, 22, 7, 5, 5, 200, { conf: "medium" }],
  ["protein shake|whey|whey protein|protein powder|scoop of protein|gold standard|optimum nutrition", "Whey protein shake (with water)", "", "1 scoop (31 g)", 31, 120, 24, 3, 1, 0, 1, 130, { count: 1 }],
  ["premier protein", "Premier Protein shake", "Premier Protein", "1 bottle (11 fl oz)", 0, 160, 30, 5, 3, 1, 1, 220, { ml: 325 }],

  // ---- Breakfast ----
  ["egg|eggs|boiled egg|hard boiled egg|poached egg", "Egg, large", "", "1 large egg (50 g)", 50, 72, 6.3, 0.4, 4.8, 0, 0.2, 71, { count: 1, piece: true }],
  ["fried egg|fried eggs", "Fried egg", "", "1 large egg", 46, 90, 6.3, 0.4, 6.8, 0, 0.2, 95, { count: 1, piece: true }],
  ["scrambled egg|scrambled eggs", "Scrambled egg", "", "1 egg (61 g)", 61, 91, 6.1, 1, 6.7, 0, 0.8, 88, { count: 1, piece: true }],
  ["egg white|egg whites", "Egg white", "", "1 large white (33 g)", 33, 17, 3.6, 0.2, 0.1, 0, 0.2, 55, { count: 1, piece: true }],
  ["bacon|bacon strip|slice of bacon", "Bacon", "", "1 slice cooked (8 g)", 8, 43, 3, 0.1, 3.3, 0, 0, 137, { count: 1, piece: true }],
  ["sausage link|breakfast sausage", "Pork breakfast sausage link", "", "1 link (27 g)", 27, 88, 5, 0.4, 7, 0, 0, 220, { count: 1, piece: true }],
  ["sausage patty", "Pork sausage patty", "", "1 patty (38 g)", 38, 130, 7, 0.5, 11, 0, 0, 300, { count: 1, piece: true }],
  ["toast|white bread|bread|slice of bread|white toast", "White bread / toast", "", "1 slice (28 g)", 28, 75, 2.6, 14, 1, 0.8, 1.5, 140, { count: 1, piece: true }],
  ["wheat bread|whole wheat bread|wheat toast|whole wheat toast", "Whole wheat bread", "", "1 slice (32 g)", 32, 80, 4, 14, 1.1, 2, 1.6, 140, { count: 1, piece: true }],
  ["sourdough|sourdough toast|sourdough bread", "Sourdough bread", "", "1 slice (32 g)", 32, 93, 3.8, 18, 0.6, 0.8, 0.8, 205, { count: 1, piece: true }],
  ["bagel", "Bagel, plain", "", "1 medium (105 g)", 105, 270, 11, 53, 1.7, 2.3, 9, 470, { count: 1, piece: true }],
  ["english muffin", "English muffin", "", "1 muffin (57 g)", 57, 134, 4.4, 26, 1, 2, 2, 240, { count: 1, piece: true }],
  ["cream cheese", "Cream cheese", "", "1 tbsp (14.5 g)", 14.5, 50, 0.9, 0.8, 5, 0, 0.5, 45],
  ["butter", "Butter", "", "1 pat (1 tsp, 5 g)", 5, 36, 0, 0, 4.1, 0, 0, 32],
  ["peanut butter|pb|jif|skippy", "Peanut butter", "", "2 tbsp (32 g)", 32, 190, 7, 8, 16, 2, 3, 140],
  ["jelly|jam", "Jelly / jam", "", "1 tbsp (20 g)", 20, 56, 0, 14, 0, 0.2, 10, 6],
  ["honey", "Honey", "", "1 tbsp (21 g)", 21, 64, 0.1, 17, 0, 0, 17, 1],
  ["syrup|maple syrup|pancake syrup", "Pancake syrup", "", "1/4 cup (80 g)", 80, 210, 0, 54, 0, 0, 48, 10],
  ["pancake|pancakes", "Pancake", "", "1 pancake (4 in, 38 g)", 38, 86, 2.4, 10.8, 3.7, 0.3, 2, 167, { count: 1, piece: true }],
  ["waffle|waffles", "Waffle", "", "1 round waffle (7 in, 75 g)", 75, 218, 5.9, 25, 10.6, 0.7, 4, 383, { count: 1, piece: true, conf: "medium" }],
  ["eggo|eggo waffles", "Eggo Homestyle waffles", "Eggo", "2 waffles (70 g)", 70, 180, 4, 27, 6, 1, 3, 340, { count: 2, piece: true }],
  ["oatmeal|oats|porridge", "Oatmeal (made with water)", "", "1 cup cooked (234 g)", 234, 166, 5.9, 28, 3.6, 4, 0.6, 9],
  ["instant oatmeal|quaker oatmeal|oatmeal packet", "Quaker Instant Oatmeal, Original", "Quaker", "1 packet (28 g)", 28, 100, 4, 19, 2, 3, 0, 75, { count: 1, piece: true }],
  ["maple and brown sugar oatmeal", "Quaker Instant Oatmeal, Maple & Brown Sugar", "Quaker", "1 packet (43 g)", 43, 160, 4, 32, 2, 3, 12, 260, { count: 1, piece: true }],
  ["cheerios", "Cheerios", "Cheerios", "1.5 cups (39 g)", 39, 140, 5, 29, 2.5, 4, 2, 190],
  ["honey nut cheerios", "Honey Nut Cheerios", "Cheerios", "1 cup (37 g)", 37, 140, 3, 30, 2, 3, 12, 210],
  ["frosted flakes", "Frosted Flakes", "Kellogg's", "1 cup (37 g)", 37, 140, 1, 34, 0, 1, 14, 190],
  ["cereal", "Breakfast cereal", "", "1 cup (37 g)", 37, 140, 3, 30, 1.5, 2, 10, 190, { conf: "medium" }],
  ["greek yogurt|chobani|fage", "Greek yogurt, plain nonfat", "", "1 container (5.3 oz, 150 g)", 150, 80, 14, 6, 0, 0, 4, 55, { count: 1 }],
  ["yogurt|yoplait", "Yogurt, fruit (Yoplait Original)", "", "1 container (6 oz, 170 g)", 170, 150, 5, 26, 2, 0, 19, 80, { count: 1 }],
  ["granola", "Granola", "", "1/2 cup (60 g)", 60, 280, 6, 38, 12, 4, 14, 20, { conf: "medium" }],

  // ---- Fruit and vegetables (USDA) ----
  ["banana|bananas", "Banana", "", "1 medium (118 g)", 118, 105, 1.3, 27, 0.4, 3.1, 14.4, 1, { count: 1, piece: true }],
  ["apple|apples", "Apple", "", "1 medium (182 g)", 182, 95, 0.5, 25, 0.3, 4.4, 19, 2, { count: 1, piece: true }],
  ["orange|oranges", "Orange", "", "1 medium (131 g)", 131, 62, 1.2, 15.4, 0.2, 3.1, 12.2, 0, { count: 1, piece: true }],
  ["clementine|clementines|cutie|cuties", "Clementine", "", "1 fruit (74 g)", 74, 35, 0.6, 8.9, 0.1, 1.3, 6.8, 1, { count: 1, piece: true }],
  ["strawberries|strawberry", "Strawberries", "", "1 cup (152 g)", 152, 49, 1, 11.7, 0.5, 3, 7.4, 2],
  ["blueberries", "Blueberries", "", "1 cup (148 g)", 148, 84, 1.1, 21, 0.5, 3.6, 14.7, 1],
  ["grapes", "Grapes", "", "1 cup (151 g)", 151, 104, 1.1, 27, 0.2, 1.4, 23, 3],
  ["avocado|avocados", "Avocado", "", "1 avocado (136 g)", 136, 227, 2.7, 11.8, 21, 9.2, 0.4, 11, { count: 1, piece: true }],
  ["watermelon", "Watermelon", "", "1 cup diced (152 g)", 152, 46, 0.9, 11.5, 0.2, 0.6, 9.4, 2],
  ["pineapple", "Pineapple", "", "1 cup chunks (165 g)", 165, 82, 0.9, 21.6, 0.2, 2.3, 16.3, 2],
  ["mango", "Mango", "", "1 cup pieces (165 g)", 165, 99, 1.4, 24.7, 0.6, 2.6, 22.5, 2],
  ["peach", "Peach", "", "1 medium (150 g)", 150, 59, 1.4, 14.3, 0.4, 2.3, 12.6, 0, { count: 1, piece: true }],
  ["pear", "Pear", "", "1 medium (178 g)", 178, 101, 0.6, 27, 0.2, 5.5, 17, 2, { count: 1, piece: true }],
  ["raisins", "Raisins", "", "1 small box (43 g)", 43, 129, 1.3, 34, 0.2, 1.6, 25, 5],
  ["broccoli", "Broccoli, cooked", "", "1 cup (156 g)", 156, 55, 3.7, 11.2, 0.6, 5.1, 2.2, 64],
  ["green beans", "Green beans, cooked", "", "1 cup (125 g)", 125, 44, 2.4, 10, 0.4, 4, 2, 1],
  ["carrots|baby carrots|carrot", "Baby carrots", "", "3 oz (85 g)", 85, 30, 0.5, 7, 0.1, 2.5, 4, 66],
  ["corn|corn on the cob", "Corn on the cob", "", "1 medium ear (90 g)", 90, 88, 3.3, 19, 1.4, 2, 6.5, 1, { count: 1, piece: true }],
  ["spinach", "Spinach, raw", "", "1 cup (30 g)", 30, 7, 0.9, 1.1, 0.1, 0.7, 0.1, 24],
  ["salad|side salad|garden salad", "Side salad (no dressing)", "", "1 bowl (100 g)", 100, 20, 1.5, 4, 0.2, 2, 2, 25, { conf: "medium" }],
  ["ranch|ranch dressing", "Ranch dressing", "", "2 tbsp (30 g)", 30, 130, 0.4, 2, 13, 0, 1, 260],
  ["caesar dressing", "Caesar dressing", "", "2 tbsp (30 g)", 30, 160, 0.5, 1, 17, 0, 1, 330],
  ["italian dressing", "Italian dressing", "", "2 tbsp (30 g)", 30, 80, 0, 3, 7, 0, 2, 480],
  ["baked potato|potato", "Baked potato", "", "1 medium (173 g)", 173, 161, 4.3, 37, 0.2, 3.8, 2, 17, { count: 1, piece: true }],
  ["sweet potato", "Sweet potato, baked", "", "1 medium (114 g)", 114, 103, 2.3, 24, 0.2, 3.8, 7.4, 41, { count: 1, piece: true }],
  ["mashed potatoes", "Mashed potatoes", "", "1 cup (210 g)", 210, 237, 3.9, 35, 8.9, 3.2, 3.5, 666],
  ["fries|french fries", "French fries", "", "1 medium order (117 g)", 117, 365, 4, 48, 17, 4.4, 0.3, 246, { conf: "medium" }],
  ["hummus", "Hummus", "", "2 tbsp (30 g)", 30, 70, 2, 4, 5, 1, 0, 120],
  ["guacamole|guac", "Guacamole", "", "2 tbsp (30 g)", 30, 50, 0.6, 2.6, 4.4, 2, 0.2, 100],
  ["salsa", "Salsa", "", "2 tbsp (32 g)", 32, 10, 0, 2, 0, 0, 1, 200],

  // ---- Grains and sides (USDA, cooked) ----
  ["rice|white rice", "White rice, cooked", "", "1 cup (158 g)", 158, 205, 4.3, 44.5, 0.4, 0.6, 0.1, 2],
  ["brown rice", "Brown rice, cooked", "", "1 cup (195 g)", 195, 218, 4.5, 46, 1.6, 3.5, 0.7, 10],
  ["fried rice", "Fried rice", "", "1 cup (137 g)", 137, 238, 5.6, 45, 4.1, 1.4, 1, 530, { conf: "medium" }],
  ["pasta|spaghetti noodles|noodles|penne", "Pasta, cooked", "", "1 cup (140 g)", 140, 221, 8.1, 43, 1.3, 2.5, 0.8, 1],
  ["spaghetti|spaghetti with marinara|pasta with marinara", "Spaghetti with marinara", "", "1 cup pasta + 1/2 cup sauce", 265, 295, 9.6, 54, 4, 5, 8, 480, { conf: "medium" }],
  ["mac and cheese|macaroni and cheese|kraft mac and cheese", "Macaroni and cheese", "", "1 cup prepared (200 g)", 200, 350, 10, 47, 13, 2, 7, 700],
  ["quinoa", "Quinoa, cooked", "", "1 cup (185 g)", 185, 222, 8.1, 39, 3.6, 5.2, 1.6, 13],
  ["black beans|beans", "Black beans, cooked", "", "1/2 cup (86 g)", 86, 114, 7.6, 20, 0.5, 7.5, 0.3, 1],
  ["tortilla|flour tortilla", "Flour tortilla (8 in)", "", "1 tortilla (49 g)", 49, 140, 4, 24, 3.5, 1, 1, 380, { count: 1, piece: true }],
  ["corn tortilla", "Corn tortilla (6 in)", "", "1 tortilla (26 g)", 26, 57, 1.5, 12, 0.7, 1.6, 0.2, 12, { count: 1, piece: true }],
  ["ramen|maruchan|instant ramen|top ramen", "Instant ramen (Maruchan)", "Maruchan", "1 package (85 g)", 85, 380, 9, 52, 14, 2, 2, 1660, { count: 1 }],
  ["cup noodles|cup of noodles", "Nissin Cup Noodles, chicken", "Nissin", "1 cup (64 g)", 64, 290, 6, 39, 12, 2, 3, 1200, { count: 1 }],
  ["chicken noodle soup|soup", "Chicken noodle soup", "", "1 cup (240 g)", 240, 70, 3.5, 9, 2.5, 0.5, 1, 890, { conf: "medium" }],
  ["chili", "Chili with beans", "", "1 cup (253 g)", 253, 270, 15, 25, 12, 7, 5, 1000, { conf: "medium" }],
  ["lasagna", "Lasagna", "", "1 piece (250 g)", 250, 400, 24, 36, 18, 3, 7, 850, { conf: "medium" }],

  // ---- Protein (USDA, cooked) ----
  ["chicken breast|grilled chicken|chicken|grilled chicken breast|baked chicken", "Chicken breast, cooked", "", "1 breast (6 oz cooked, 172 g)", 172, 284, 53.4, 0, 6.2, 0, 0, 127, { count: 1, piece: true }],
  ["chicken thigh|chicken thighs", "Chicken thigh, cooked (no skin)", "", "1 thigh (52 g)", 52, 109, 13.5, 0, 5.7, 0, 0, 46, { count: 1, piece: true }],
  ["chicken wing|chicken wings|wings|buffalo wings", "Chicken wing (fried, sauced)", "", "1 wing", 35, 90, 7.5, 0.5, 6.5, 0, 0, 180, { count: 1, piece: true, conf: "medium" }],
  ["chicken tender|chicken tenders|chicken strips|chicken fingers", "Chicken tender (breaded)", "", "1 piece (45 g)", 45, 120, 8, 7, 6.5, 0.4, 0, 260, { count: 1, piece: true, conf: "medium" }],
  ["ground beef|burger patty|hamburger patty|beef patty", "Ground beef 80/20, cooked", "", "3 oz (85 g)", 85, 230, 22, 0, 15, 0, 0, 70],
  ["steak|sirloin|sirloin steak", "Sirloin steak, cooked", "", "6 oz (170 g)", 170, 350, 52, 0, 14, 0, 0, 110, { conf: "medium" }],
  ["ribeye|ribeye steak", "Ribeye steak, cooked", "", "8 oz (227 g)", 227, 650, 54, 0, 47, 0, 0, 130, { conf: "medium" }],
  ["salmon", "Salmon, cooked", "", "4 oz (113 g)", 113, 233, 25, 0, 14, 0, 0, 69],
  ["tuna|canned tuna|tuna fish", "Tuna, canned in water", "", "1 can drained (4 oz, 113 g)", 113, 130, 29, 0, 1, 0, 0, 370, { count: 1 }],
  ["shrimp", "Shrimp, cooked", "", "3 oz (85 g)", 85, 84, 20, 0.2, 0.3, 0, 0, 190],
  ["pork chop|pork chops", "Pork chop, cooked", "", "1 chop (140 g)", 140, 290, 39, 0, 14, 0, 0, 80, { count: 1, piece: true, conf: "medium" }],
  ["turkey|deli turkey|sliced turkey|turkey slices", "Deli turkey", "", "2 oz (56 g)", 56, 60, 10, 2, 1, 0, 1, 500],
  ["ham|deli ham", "Deli ham", "", "2 oz (56 g)", 56, 60, 9, 2, 1.5, 0, 1, 600],
  ["hot dog|hotdog", "Hot dog in a bun", "", "1 hot dog", 95, 280, 10, 24, 16, 1, 4, 720, { count: 1, piece: true }],
  ["tofu", "Tofu, firm", "", "3 oz (85 g)", 85, 80, 9, 2, 4.5, 1, 0, 10],
  ["cheddar|cheddar cheese|cheese|slice of cheese", "Cheddar cheese", "", "1 oz (28 g)", 28, 113, 7, 0.4, 9.4, 0, 0.1, 176],
  ["american cheese|kraft singles", "American cheese slice", "", "1 slice (19 g)", 19, 60, 3, 2, 4.5, 0, 1, 250, { count: 1, piece: true }],
  ["string cheese", "String cheese", "", "1 stick (28 g)", 28, 80, 7, 1, 6, 0, 0, 200, { count: 1, piece: true }],

  // ---- Everyday meals (typical home / deli versions) ----
  ["turkey sandwich", "Turkey sandwich", "", "1 sandwich", 0, 350, 24, 34, 12, 4, 5, 1200, { count: 1, piece: true, conf: "medium" }],
  ["ham and cheese sandwich|ham sandwich", "Ham and cheese sandwich", "", "1 sandwich", 0, 350, 20, 33, 15, 2, 5, 1300, { count: 1, piece: true, conf: "medium" }],
  ["pb and j|pbj|peanut butter and jelly|peanut butter and jelly sandwich|peanut butter sandwich", "Peanut butter and jelly sandwich", "", "1 sandwich", 0, 400, 12, 49, 18, 3, 16, 430, { count: 1, piece: true }],
  ["grilled cheese", "Grilled cheese sandwich", "", "1 sandwich", 0, 370, 13, 30, 22, 1.5, 4, 900, { count: 1, piece: true, conf: "medium" }],
  ["cheeseburger|burger|hamburger", "Cheeseburger (restaurant)", "", "1 burger", 0, 550, 30, 40, 30, 2, 8, 1000, { count: 1, piece: true, conf: "medium" }],
  ["chicken sandwich", "Fried chicken sandwich", "", "1 sandwich", 0, 450, 28, 40, 19, 2, 6, 1100, { count: 1, piece: true, conf: "medium" }],
  ["chicken caesar salad|caesar salad", "Chicken Caesar salad (with dressing)", "", "1 entree salad", 0, 440, 33, 12, 29, 3, 3, 1000, { conf: "medium" }],
  ["taco|tacos", "Taco (ground beef, hard shell)", "", "1 taco", 0, 170, 8, 13, 9, 2, 1, 330, { count: 1, piece: true }],
  ["burrito", "Burrito (chicken, rice, beans, cheese)", "", "1 burrito", 0, 650, 35, 80, 20, 8, 3, 1500, { count: 1, piece: true, conf: "low" }],
  ["quesadilla", "Chicken quesadilla", "", "1 quesadilla", 0, 530, 30, 40, 28, 2, 2, 1100, { count: 1, piece: true, conf: "medium" }],
  ["pizza|cheese pizza|slice of pizza|pizza slice", "Cheese pizza", "", "1 slice (1/8 of 14 in)", 107, 285, 12.2, 35.7, 10.4, 2.5, 3.8, 640, { count: 1, piece: true }],
  ["pepperoni pizza", "Pepperoni pizza", "", "1 slice (1/8 of 14 in)", 111, 313, 13, 35.5, 13, 2.5, 3.8, 700, { count: 1, piece: true }],
  ["little caesars|little caesars pizza", "Little Caesars Classic Pepperoni", "Little Caesars", "1 slice (1/8 of 14 in)", 0, 280, 13, 31, 11, 2, 3, 560, { count: 1, piece: true }],
  ["hot pocket|hot pockets", "Hot Pockets Pepperoni Pizza", "Hot Pockets", "1 sandwich (127 g)", 127, 350, 13, 37, 17, 2, 5, 700, { count: 1, piece: true, conf: "medium" }],
  ["california roll|sushi", "California roll", "", "1 roll (8 pieces)", 0, 260, 9, 38, 7, 3, 7, 560, { count: 8, conf: "medium" }],
  ["spicy tuna roll", "Spicy tuna roll", "", "1 roll (8 pieces)", 0, 290, 12, 37, 11, 2, 5, 500, { count: 8, conf: "medium" }],

  // ---- McDonald's (US menu values) ----
  ["mcdonalds big mac|big mac", "McDonald's Big Mac", "McDonald's", "1 sandwich", 0, 590, 25, 46, 34, 3, 9, 1050, { count: 1, piece: true }],
  ["mcdonalds quarter pounder|quarter pounder|qpc|quarter pounder with cheese", "McDonald's Quarter Pounder with Cheese", "McDonald's", "1 sandwich", 0, 520, 30, 42, 26, 2, 10, 1140, { count: 1, piece: true }],
  ["mcdonalds mcdouble|mcdouble", "McDonald's McDouble", "McDonald's", "1 sandwich", 0, 400, 22, 33, 20, 2, 7, 920, { count: 1, piece: true }],
  ["mcdonalds cheeseburger", "McDonald's Cheeseburger", "McDonald's", "1 sandwich", 0, 300, 15, 32, 13, 2, 7, 720, { count: 1, piece: true }],
  ["mcdonalds hamburger", "McDonald's Hamburger", "McDonald's", "1 sandwich", 0, 250, 12, 31, 9, 1, 6, 510, { count: 1, piece: true }],
  ["mcdonalds double cheeseburger", "McDonald's Double Cheeseburger", "McDonald's", "1 sandwich", 0, 450, 25, 34, 24, 2, 7, 1110, { count: 1, piece: true }],
  ["mcdonalds mcchicken|mcchicken", "McDonald's McChicken", "McDonald's", "1 sandwich", 0, 400, 14, 39, 21, 1, 5, 560, { count: 1, piece: true }],
  ["mcdonalds filet o fish|filet o fish|fish fillet", "McDonald's Filet-O-Fish", "McDonald's", "1 sandwich", 0, 390, 16, 38, 19, 2, 5, 560, { count: 1, piece: true }],
  ["mcdonalds nuggets|mcnuggets|chicken mcnuggets|mcdonalds chicken nuggets", "McDonald's Chicken McNuggets", "McDonald's", "6 pieces", 0, 250, 14, 15, 15, 1, 0, 500, { count: 6 }],
  ["mcdonalds fries|mcdonalds french fries", "McDonald's fries, small", "McDonald's", "small (71 g)", 71, 230, 3, 31, 11, 3, 0, 180, { size: "small" }],
  ["mcdonalds fries|mcdonalds french fries", "McDonald's fries, medium", "McDonald's", "medium (111 g)", 111, 320, 5, 43, 15, 4, 0, 260, { size: "medium", def: true }],
  ["mcdonalds fries|mcdonalds french fries", "McDonald's fries, large", "McDonald's", "large (150 g)", 150, 480, 7, 65, 23, 6, 0, 400, { size: "large" }],
  ["mcdonalds egg mcmuffin|egg mcmuffin", "McDonald's Egg McMuffin", "McDonald's", "1 sandwich", 0, 310, 17, 30, 13, 2, 3, 770, { count: 1, piece: true }],
  ["mcdonalds sausage mcmuffin with egg|sausage mcmuffin with egg|sausage egg mcmuffin", "McDonald's Sausage McMuffin with Egg", "McDonald's", "1 sandwich", 0, 480, 20, 30, 31, 2, 2, 820, { count: 1, piece: true }],
  ["mcdonalds hash brown|hash brown|hashbrown", "McDonald's Hash Browns", "McDonald's", "1 hash brown", 0, 140, 2, 18, 8, 2, 0, 310, { count: 1, piece: true }],
  ["mcflurry|oreo mcflurry", "McDonald's Oreo McFlurry, regular", "McDonald's", "regular", 0, 510, 12, 80, 16, 1, 64, 280],

  // ---- Other chains (US menu values) ----
  ["burger king whopper|whopper", "Burger King Whopper", "Burger King", "1 sandwich", 0, 660, 28, 49, 40, 2, 11, 980, { count: 1, piece: true }],
  ["whopper jr|whopper junior", "Burger King Whopper Jr.", "Burger King", "1 sandwich", 0, 330, 14, 28, 18, 1, 7, 520, { count: 1, piece: true, conf: "medium" }],
  ["wendys baconator|baconator", "Wendy's Baconator", "Wendy's", "1 sandwich", 0, 960, 57, 38, 66, 1, 8, 1540, { count: 1, piece: true, conf: "medium" }],
  ["wendys spicy chicken sandwich|wendys spicy chicken", "Wendy's Spicy Chicken Sandwich", "Wendy's", "1 sandwich", 0, 490, 29, 50, 20, 3, 5, 1310, { count: 1, piece: true, conf: "medium" }],
  ["wendys frosty|frosty", "Wendy's Chocolate Frosty, small", "Wendy's", "small (12 oz)", 0, 350, 9, 56, 9, 0, 47, 160, { conf: "medium" }],
  ["wendys fries", "Wendy's fries, medium", "Wendy's", "medium", 0, 350, 4, 45, 17, 4, 0, 330, { conf: "medium" }],
  ["chick fil a sandwich|chick fil a chicken sandwich|chickfila sandwich|chick fil a", "Chick-fil-A Chicken Sandwich", "Chick-fil-A", "1 sandwich", 0, 420, 29, 41, 18, 1, 6, 1460, { count: 1, piece: true }],
  ["chick fil a spicy chicken sandwich|chick fil a spicy", "Chick-fil-A Spicy Chicken Sandwich", "Chick-fil-A", "1 sandwich", 0, 450, 28, 42, 19, 3, 6, 1620, { count: 1, piece: true }],
  ["chick fil a nuggets|chickfila nuggets", "Chick-fil-A Nuggets", "Chick-fil-A", "8 count", 0, 250, 27, 11, 11, 0, 1, 1210, { count: 8 }],
  ["chick fil a grilled nuggets|grilled nuggets", "Chick-fil-A Grilled Nuggets", "Chick-fil-A", "8 count", 0, 130, 25, 1, 3, 0, 1, 440, { count: 8 }],
  ["chick fil a fries|waffle fries|chick fil a waffle fries", "Chick-fil-A Waffle Fries, medium", "Chick-fil-A", "medium", 0, 420, 5, 45, 24, 5, 1, 240],
  ["chick fil a sauce", "Chick-fil-A Sauce", "Chick-fil-A", "1 packet (28 g)", 28, 140, 0, 6, 13, 0, 6, 170, { count: 1, piece: true }],
  ["taco bell crunchy taco|crunchy taco", "Taco Bell Crunchy Taco", "Taco Bell", "1 taco", 0, 170, 8, 13, 9, 3, 1, 310, { count: 1, piece: true }],
  ["taco bell soft taco|soft taco", "Taco Bell Soft Taco", "Taco Bell", "1 taco", 0, 180, 9, 18, 9, 3, 1, 500, { count: 1, piece: true }],
  ["crunchwrap|crunchwrap supreme", "Taco Bell Crunchwrap Supreme", "Taco Bell", "1 item", 0, 530, 16, 71, 21, 6, 6, 1200, { count: 1, piece: true }],
  ["chalupa|chalupa supreme", "Taco Bell Chalupa Supreme (beef)", "Taco Bell", "1 item", 0, 350, 13, 30, 20, 3, 4, 580, { count: 1, piece: true }],
  ["bean burrito|taco bell bean burrito", "Taco Bell Bean Burrito", "Taco Bell", "1 burrito", 0, 350, 13, 54, 9, 10, 3, 1000, { count: 1, piece: true }],
  ["cheesy gordita crunch|gordita crunch", "Taco Bell Cheesy Gordita Crunch", "Taco Bell", "1 item", 0, 500, 20, 41, 28, 4, 5, 850, { count: 1, piece: true }],
  ["nachos bellgrande|nachos bell grande", "Taco Bell Nachos BellGrande", "Taco Bell", "1 order", 0, 740, 16, 82, 38, 13, 5, 1050, { conf: "medium" }],
  ["taco bell quesadilla|chicken quesadilla taco bell", "Taco Bell Chicken Quesadilla", "Taco Bell", "1 item", 0, 510, 26, 37, 27, 3, 4, 1250, { count: 1, piece: true }],
  ["doritos locos taco|doritos locos", "Taco Bell Doritos Locos Taco", "Taco Bell", "1 taco", 0, 170, 8, 13, 9, 3, 1, 340, { count: 1, piece: true }],
  ["chipotle bowl|chipotle burrito bowl|chipotle chicken bowl", "Chipotle chicken burrito bowl", "Chipotle", "chicken, white rice, black beans, salsa, cheese, lettuce", 0, 660, 50, 68, 21, 9, 4, 1660, { derived: true, conf: "medium" }],
  ["chipotle burrito|chipotle chicken burrito", "Chipotle chicken burrito", "Chipotle", "chicken, white rice, black beans, salsa, cheese, lettuce", 0, 980, 59, 118, 30, 12, 4, 2260, { derived: true, conf: "medium" }],
  ["subway turkey|subway 6 inch turkey|subway turkey sub", "Subway 6-inch Oven Roasted Turkey", "Subway", "6-inch sub, vegetables, no cheese or sauce", 0, 280, 20, 46, 3.5, 5, 7, 760, { conf: "medium" }],
  ["subway italian bmt|italian bmt|subway bmt", "Subway 6-inch Italian B.M.T.", "Subway", "6-inch sub", 0, 410, 19, 44, 16, 5, 7, 1240, { conf: "medium" }],
  ["panda express orange chicken|orange chicken", "Panda Express Orange Chicken", "Panda Express", "1 entree (5.7 oz)", 0, 490, 25, 51, 23, 0, 19, 820],
  ["panda express chow mein|chow mein", "Panda Express Chow Mein", "Panda Express", "1 side (9.4 oz)", 0, 510, 13, 80, 20, 6, 9, 860],
  ["panda express fried rice", "Panda Express Fried Rice", "Panda Express", "1 side (9.3 oz)", 0, 520, 11, 85, 16, 1, 3, 850],
  ["beijing beef|panda express beijing beef", "Panda Express Beijing Beef", "Panda Express", "1 entree", 0, 470, 13, 46, 26, 1, 24, 660],
  ["kung pao chicken|panda express kung pao chicken", "Panda Express Kung Pao Chicken", "Panda Express", "1 entree", 0, 290, 16, 14, 19, 2, 6, 970],
  ["broccoli beef|beef and broccoli|panda express broccoli beef", "Panda Express Broccoli Beef", "Panda Express", "1 entree", 0, 150, 9, 13, 7, 2, 7, 520],
  ["honey walnut shrimp", "Panda Express Honey Walnut Shrimp", "Panda Express", "1 entree", 0, 360, 13, 35, 23, 2, 9, 440],
  ["panda express white rice|panda express steamed rice", "Panda Express White Steamed Rice", "Panda Express", "1 side", 0, 380, 7, 87, 0, 0, 0, 0],
  ["kfc breast|kfc original breast|kfc chicken breast", "KFC Original Recipe breast", "KFC", "1 piece", 0, 390, 39, 11, 21, 2, 0, 1190, { count: 1, piece: true }],
  ["kfc drumstick|kfc leg", "KFC Original Recipe drumstick", "KFC", "1 piece", 0, 130, 12, 4, 8, 0, 0, 430, { count: 1, piece: true }],
  ["kfc thigh", "KFC Original Recipe thigh", "KFC", "1 piece", 0, 280, 19, 8, 19, 1, 0, 910, { count: 1, piece: true }],
  ["kfc wing", "KFC Original Recipe wing", "KFC", "1 piece", 0, 130, 10, 4, 8, 0, 0, 380, { count: 1, piece: true }],
  ["popeyes chicken sandwich|popeyes sandwich", "Popeyes Classic Chicken Sandwich", "Popeyes", "1 sandwich", 0, 700, 28, 50, 42, 2, 9, 1440, { count: 1, piece: true }],
  ["five guys cheeseburger|five guys burger", "Five Guys Cheeseburger", "Five Guys", "1 burger", 0, 980, 47, 40, 55, 2, 8, 1050, { count: 1, piece: true }],
  ["five guys fries", "Five Guys fries, little", "Five Guys", "little", 0, 526, 8, 72, 23, 8, 2, 531, { size: "small" }],
  ["five guys fries", "Five Guys fries, regular", "Five Guys", "regular", 0, 953, 13, 131, 41, 15, 4, 962, { size: "medium", def: true }],
  ["in n out double double|double double", "In-N-Out Double-Double", "In-N-Out", "1 burger", 0, 670, 37, 39, 41, 3, 10, 1440, { count: 1, piece: true }],
  ["in n out cheeseburger", "In-N-Out Cheeseburger", "In-N-Out", "1 burger", 0, 480, 22, 39, 27, 3, 10, 1000, { count: 1, piece: true }],
  ["in n out fries", "In-N-Out French Fries", "In-N-Out", "1 order", 0, 370, 6, 49, 15, 6, 0, 250],
  ["arbys roast beef|arbys classic roast beef", "Arby's Classic Roast Beef", "Arby's", "1 sandwich", 0, 360, 23, 37, 14, 2, 5, 970, { count: 1, piece: true }],
  ["raising canes chicken finger|canes chicken finger|canes finger", "Raising Cane's chicken finger", "Raising Cane's", "1 finger", 0, 130, 13, 6, 6, 0, 0, 220, { count: 1, piece: true, conf: "medium" }],
  ["canes sauce|raising canes sauce", "Raising Cane's Sauce", "Raising Cane's", "1 cup (1 oz)", 0, 190, 0, 4, 19, 0, 3, 290, { count: 1, piece: true, conf: "medium" }],

  // ---- Starbucks (grande 16 fl oz, 2% milk, label values) ----
  ["starbucks latte|starbucks caffe latte", "Starbucks Caffè Latte", "Starbucks", "grande (16 fl oz)", 0, 190, 13, 19, 7, 0, 18, 170, { ml: 473 }],
  ["starbucks caramel macchiato|caramel macchiato", "Starbucks Caramel Macchiato", "Starbucks", "grande (16 fl oz)", 0, 250, 10, 35, 7, 0, 33, 150, { ml: 473 }],
  ["starbucks caramel latte|caramel latte", "Starbucks latte with caramel syrup", "Starbucks", "grande (16 fl oz, 4 pumps caramel)", 0, 270, 13, 39, 7, 0, 38, 190, { ml: 473, derived: true }],
  ["starbucks vanilla latte|vanilla latte", "Starbucks Vanilla Latte", "Starbucks", "grande (16 fl oz)", 0, 250, 12, 37, 6, 0, 35, 150, { ml: 473 }],
  ["starbucks caramel frappuccino|caramel frappuccino|caramel frap", "Starbucks Caramel Frappuccino", "Starbucks", "grande (16 fl oz)", 0, 380, 5, 55, 15, 0, 54, 230, { ml: 473 }],
  ["starbucks mocha frappuccino|mocha frappuccino|frappuccino", "Starbucks Mocha Frappuccino", "Starbucks", "grande (16 fl oz)", 0, 370, 5, 54, 15, 2, 51, 220, { ml: 473 }],
  ["pumpkin spice latte|psl|starbucks pumpkin spice latte", "Starbucks Pumpkin Spice Latte", "Starbucks", "grande (16 fl oz)", 0, 390, 14, 52, 14, 0, 50, 240, { ml: 473 }],
  ["white chocolate mocha|starbucks white mocha|white mocha", "Starbucks White Chocolate Mocha", "Starbucks", "grande (16 fl oz)", 0, 430, 15, 53, 18, 0, 53, 260, { ml: 473 }],
  ["starbucks mocha|caffe mocha|mocha", "Starbucks Caffè Mocha", "Starbucks", "grande (16 fl oz)", 0, 370, 13, 43, 15, 4, 35, 150, { ml: 473 }],
  ["starbucks cold brew|cold brew", "Starbucks Cold Brew (black)", "Starbucks", "grande (16 fl oz)", 0, 5, 0, 0, 0, 0, 0, 15, { ml: 473 }],
  ["vanilla sweet cream cold brew", "Starbucks Vanilla Sweet Cream Cold Brew", "Starbucks", "grande (16 fl oz)", 0, 110, 1, 14, 5, 0, 14, 25, { ml: 473 }],
  ["starbucks iced coffee", "Starbucks Iced Coffee (sweetened)", "Starbucks", "grande (16 fl oz)", 0, 80, 0, 20, 0, 0, 20, 10, { ml: 473 }],
  ["pink drink|starbucks pink drink", "Starbucks Pink Drink", "Starbucks", "grande (16 fl oz)", 0, 140, 1, 27, 2.5, 1, 25, 65, { ml: 473 }],
  ["strawberry acai refresher|starbucks refresher|refresher", "Starbucks Strawberry Açaí Refresher", "Starbucks", "grande (16 fl oz)", 0, 100, 0, 23, 0, 0, 20, 10, { ml: 473 }],
  ["chai latte|chai tea latte|starbucks chai", "Starbucks Chai Tea Latte", "Starbucks", "grande (16 fl oz)", 0, 240, 8, 45, 4.5, 0, 42, 115, { ml: 473 }],
  ["matcha latte|starbucks matcha", "Starbucks Matcha Tea Latte", "Starbucks", "grande (16 fl oz)", 0, 240, 12, 34, 7, 1, 32, 160, { ml: 473 }],
  ["americano|starbucks americano", "Starbucks Caffè Americano", "Starbucks", "grande (16 fl oz)", 0, 15, 1, 3, 0, 0, 0, 10, { ml: 473 }],
  ["egg bites|starbucks egg bites", "Starbucks Bacon & Gruyère Egg Bites", "Starbucks", "2 egg bites", 0, 300, 19, 9, 20, 0, 2, 680],
  ["starbucks banana bread|banana bread", "Starbucks Banana Walnut & Pecan Loaf", "Starbucks", "1 slice", 0, 420, 6, 59, 18, 2, 32, 320, { conf: "medium" }],
  ["latte", "Latte (2% milk)", "", "12 fl oz", 0, 150, 10, 15, 6, 0, 14, 140, { ml: 355 }],
  ["coffee|black coffee", "Coffee, black", "", "8 fl oz", 0, 2, 0.3, 0, 0, 0, 0, 5, { ml: 237 }],
  ["coffee with cream and sugar", "Coffee with cream and sugar", "", "12 fl oz (1 tbsp cream, 2 tsp sugar)", 0, 70, 0.5, 9, 3.5, 0, 9, 10, { ml: 355, derived: true }],

  // ---- Drinks (label values) ----
  ["coke|coca cola|cocacola|coca-cola|cola", "Coca-Cola", "Coca-Cola", "1 can (12 fl oz)", 0, 140, 0, 39, 0, 0, 39, 45, { ml: 355 }],
  ["diet coke", "Diet Coke", "Coca-Cola", "1 can (12 fl oz)", 0, 0, 0, 0, 0, 0, 0, 40, { ml: 355 }],
  ["coke zero|coca cola zero", "Coca-Cola Zero Sugar", "Coca-Cola", "1 can (12 fl oz)", 0, 0, 0, 0, 0, 0, 0, 40, { ml: 355 }],
  ["pepsi", "Pepsi", "Pepsi", "1 can (12 fl oz)", 0, 150, 0, 41, 0, 0, 41, 30, { ml: 355 }],
  ["sprite", "Sprite", "Sprite", "1 can (12 fl oz)", 0, 140, 0, 38, 0, 0, 38, 65, { ml: 355 }],
  ["dr pepper|doctor pepper", "Dr Pepper", "Dr Pepper", "1 can (12 fl oz)", 0, 150, 0, 40, 0, 0, 39, 55, { ml: 355 }],
  ["mountain dew|mtn dew", "Mountain Dew", "Mountain Dew", "1 can (12 fl oz)", 0, 170, 0, 46, 0, 0, 46, 60, { ml: 355 }],
  ["root beer|a and w", "Root beer", "", "1 can (12 fl oz)", 0, 170, 0, 46, 0, 0, 45, 50, { ml: 355 }],
  ["ginger ale", "Ginger ale", "", "1 can (12 fl oz)", 0, 140, 0, 36, 0, 0, 35, 55, { ml: 355 }],
  ["soda|pop|soft drink", "Soda (regular)", "", "1 can (12 fl oz)", 0, 150, 0, 40, 0, 0, 40, 45, { ml: 355, conf: "medium" }],
  ["red bull", "Red Bull", "Red Bull", "1 can (8.4 fl oz)", 0, 110, 1, 28, 0, 0, 27, 105, { ml: 250 }],
  ["sugar free red bull", "Red Bull Sugarfree", "Red Bull", "1 can (8.4 fl oz)", 0, 5, 0, 0, 0, 0, 0, 100, { ml: 250 }],
  ["monster|monster energy", "Monster Energy", "Monster", "1 can (16 fl oz)", 0, 210, 0, 54, 0, 0, 54, 370, { ml: 473 }],
  ["monster zero|monster ultra|zero ultra", "Monster Zero Ultra", "Monster", "1 can (16 fl oz)", 0, 10, 0, 4, 0, 0, 0, 340, { ml: 473 }],
  ["celsius", "Celsius", "Celsius", "1 can (12 fl oz)", 0, 10, 0, 2, 0, 0, 0, 0, { ml: 355 }],
  ["bang|bang energy", "Bang Energy", "Bang", "1 can (16 fl oz)", 0, 0, 0, 0, 0, 0, 0, 40, { ml: 473 }],
  ["gatorade", "Gatorade Thirst Quencher", "Gatorade", "1 bottle (20 fl oz)", 0, 140, 0, 36, 0, 0, 34, 270, { ml: 591 }],
  ["powerade", "Powerade", "Powerade", "1 bottle (20 fl oz)", 0, 130, 0, 35, 0, 0, 34, 250, { ml: 591 }],
  ["orange juice|oj", "Orange juice", "", "1 cup (8 fl oz)", 0, 112, 1.7, 26, 0.5, 0.5, 21, 2, { ml: 240 }],
  ["apple juice", "Apple juice", "", "1 cup (8 fl oz)", 0, 114, 0.2, 28, 0.3, 0.5, 24, 10, { ml: 240 }],
  ["lemonade", "Lemonade", "", "1 cup (8 fl oz)", 0, 110, 0, 28, 0, 0, 27, 15, { ml: 240 }],
  ["sweet tea", "Sweet tea", "", "16 fl oz", 0, 160, 0, 42, 0, 0, 42, 10, { ml: 473, conf: "medium" }],
  ["arizona|arizona green tea|arizona tea", "AriZona Green Tea with Ginseng and Honey", "AriZona", "8 fl oz", 0, 70, 0, 18, 0, 0, 17, 10, { ml: 240 }],
  ["milk|2 percent milk|2% milk|reduced fat milk", "Milk, 2%", "", "1 cup (8 fl oz)", 0, 122, 8.1, 11.7, 4.8, 0, 12.3, 115, { ml: 240 }],
  ["whole milk", "Milk, whole", "", "1 cup (8 fl oz)", 0, 149, 7.7, 11.7, 7.9, 0, 12.3, 105, { ml: 240 }],
  ["skim milk|fat free milk|nonfat milk", "Milk, skim", "", "1 cup (8 fl oz)", 0, 83, 8.3, 12.2, 0.2, 0, 12.5, 103, { ml: 240 }],
  ["chocolate milk", "Chocolate milk (2%)", "", "1 cup (8 fl oz)", 0, 190, 8, 30, 5, 1, 28, 160, { ml: 240 }],
  ["almond milk", "Almond milk, unsweetened", "", "1 cup (8 fl oz)", 0, 30, 1, 1, 2.5, 0, 0, 170, { ml: 240 }],
  ["oat milk|oatly", "Oat milk", "", "1 cup (8 fl oz)", 0, 120, 3, 16, 5, 2, 7, 100, { ml: 240 }],
  ["boba|bubble tea|milk tea", "Milk tea with boba", "", "16 fl oz", 0, 350, 3, 70, 7, 1, 45, 70, { ml: 473, conf: "low" }],
  ["water|sparkling water|la croix|lacroix", "Water", "", "1 bottle (16.9 fl oz)", 0, 0, 0, 0, 0, 0, 0, 0, { ml: 500 }],
  ["beer", "Beer, regular", "", "12 fl oz", 0, 153, 1.6, 12.6, 0, 0, 0, 14, { ml: 355 }],
  ["light beer|bud light", "Bud Light", "Bud Light", "12 fl oz", 0, 110, 0.9, 6.6, 0, 0, 0, 10, { ml: 355 }],
  ["michelob ultra", "Michelob Ultra", "Michelob", "12 fl oz", 0, 95, 0.6, 2.6, 0, 0, 0, 0, { ml: 355 }],
  ["coors light", "Coors Light", "Coors", "12 fl oz", 0, 102, 1, 5, 0, 0, 0, 0, { ml: 355 }],
  ["corona|corona extra", "Corona Extra", "Corona", "12 fl oz", 0, 148, 1.2, 14, 0, 0, 0, 0, { ml: 355 }],
  ["white claw|hard seltzer", "White Claw hard seltzer", "White Claw", "12 fl oz", 0, 100, 0, 2, 0, 0, 2, 20, { ml: 355 }],
  ["wine|red wine|white wine|glass of wine", "Wine", "", "1 glass (5 fl oz)", 0, 125, 0.1, 3.8, 0, 0, 0.9, 6, { ml: 148 }],
  ["shot|vodka|whiskey|tequila|rum", "Liquor (80 proof)", "", "1 shot (1.5 fl oz)", 0, 97, 0, 0, 0, 0, 0, 0, { ml: 44, count: 1 }],
  ["margarita", "Margarita", "", "1 drink", 0, 270, 0, 36, 0, 0, 32, 10, { conf: "low" }],
];

/** One standard serving's nutrition. Sodium is mg, everything else grams (calories kcal). */
export type Nutrients = {
  calories: number;
  protein_g: number;
  carbs_g: number;
  fat_g: number;
  fiber_g: number;
  sugar_g: number;
  sodium_mg: number;
};

export type FoodRef = {
  aliases: string[];
  name: string;
  brand: string | null;
  serving: string;
  grams: number | null;
  ml: number | null;
  per: Nutrients;
  size: string | null;
  isDefaultSize: boolean;
  count: number | null;
  byPiece: boolean;
  /** "label" = the maker's published values; "usda" = USDA FoodData Central standard serving. */
  source: "label" | "usda";
  derived: boolean;
  confidence: "high" | "medium" | "low";
};

export const FOOD_REFERENCE: FoodRef[] = FOOD_ROWS.map(([aliases, name, brand, serving, grams, kcal, p, c, f, fib, sug, na, o = {}]) => ({
  aliases: aliases.split("|").map((a) => a.trim()).filter(Boolean),
  name,
  brand: brand || null,
  serving,
  grams: grams > 0 ? grams : null,
  ml: o.ml ?? null,
  per: { calories: kcal, protein_g: p, carbs_g: c, fat_g: f, fiber_g: fib, sugar_g: sug, sodium_mg: na },
  size: o.size ?? null,
  isDefaultSize: o.def ?? false,
  count: o.count ?? null,
  byPiece: o.piece ?? false,
  source: brand ? "label" : "usda",
  derived: o.derived ?? false,
  confidence: o.conf ?? (o.derived ? "medium" : "high"),
}));
void D;
