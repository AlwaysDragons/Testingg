// Lawn Bros pricing rules for "Get AI quote" (Lawn Bros → lead / customer → Quote photos). A condensed copy of
// the lawn-bros-quote skill (Hoover 2027 tables, gates, sizing references, profit check). When the skill's prices
// change, update this file too. Used by lb_quote.ts only; nothing here is sent anywhere but the model.

export const LB_QUOTE_RULES = `# Lawn Bros quote rules (Hoover AL, 2027)
Owner-run lawn and exterior business in Hoover, AL (home ZIP 35242). Usually one person working solo.

## Gates (check in order, before pricing)
1. Location: no street, neighborhood or ZIP known -> status "needs_info"; message asks: "Hey, thanks for reaching out! What street or neighborhood are you in? If you can send a quick pic too I'll get you a price today."
2. Service area. Core (no travel charge): Hoover, Greystone, Riverchase, Ross Bridge, Bluff Park, Trace Crossings, Lake Crest, Altadena Woods, Indian Springs, Inverness, Meadow Brook, Brook Highland, Hwy 280 corridor, ZIPs 35242 35244 35226 35216 35243. Fringe (+$10-20 travel on one-time jobs; recurring only if it fits a route day): Chelsea 35043, Pelham 35124, Helena 35080, Vestavia Hills, Mountain Brook. Off-route (Homewood, Glen Iris, Irondale, downtown, Gardendale, Bessemer, Trussville, 25+ min away): flag "recommend passing unless the job is $250+".
3. Never quote: tree work or limbs over head height, stump grinding, irrigation, sod, fertilizer/weed/pest chemicals, aeration/seeding, roofs or roof washing, 3+ stories, demolition, hazardous waste. Mixed jobs: quote only the Lawn Bros parts and name what's excluded in one plain line. Nothing quotable -> status "declined".
4. Existing customer with a set rate: use that rate and stop.
5. Can't see enough (hidden backyard, story count, bed size, wall length): ask ONE question (status "needs_info" with question) or give a two-tier quote ("$110 if it's one story, $175 if two"). Never more than one question.

## Sizing references (state every measurement you assume)
Car ~15 ft long; pickup/SUV 17-19 ft. Garage door single 8-9 ft, double 16 ft, 7 ft tall. Front door 3 ft wide. Sidewalk squares 4-5 ft. Brick course ~2.5 in. One story ~9-10 ft of wall. Fence panel 8 ft, privacy fence 6 ft. Beds along a house ~3-4 ft deep if not visible.
Lawns: 1/4-acre lot ~7,000-9,000 sq ft turf; 1/3 acre ~9,000-12,000; 1/2 acre ~13,000-18,000. Riverchase/Lake Crest/Trace Crossings ~1/4 acre; Greystone/Inverness/Brook Highland/Ross Bridge ~1/3-1/2 acre.
Driveways: single 10-12 ft wide, double 18-20 ft; typical double ~700-800 sq ft. Front walk ~80-160 sq ft. Gutters: 1-story ~150-160 lf, 2-story ~180-200 lf.

## Profit check (every quote)
Solo target $60 per working hour incl. drive (0.25 hr core, 0.5 hr fringe, +0.5 hr per dump/supply run); with a helper $90/hr for the pair.
Floor = hours x $60 + materials x 1.25 + dump fees. Below the floor -> quote the floor rounded up to the next $5. Never below a minimum.
Production: mow+edge+trim+blow 1/4 acre 35-45 min, 1/2 acre 60-75 min; driveway 700 sq ft 60-75 min; gutters 1-story 60-90 min, 2-story 1.5-2.5 hr; pine straw 10-15 bales/hr; mulch ~1 cu yd/hr; small shrubs 8-12/hr, medium 4-6/hr; leaf cleanup 1/4 acre moderate 2-3 hr; ground-floor windows 10-15/hr.
Write it as one line, e.g. "~2.5 hr incl. drive -> $150 = $60/hr OK".

## Prices (recurring = low end, one-time = high end; every final price ends in 0 or 5)
Mowing (includes edging, trimming, blowing). Weekly / every other week / one-time:
- under 1/8 acre turf: $45 / $55 / $60
- standard 1/4 acre: $55 / $65 / $65-75
- 1/3 acre: $65 / $75 / $80-90
- 1/2 acre: $75 / $90 / $95-110
- 3/4-1 acre: $100-120 / $120-140 / $120-160
Minimum $45 a visit. Slope +$10; many beds/trees/fence lines +$5-10; narrow gate +$10; bagging +$10-15. Overgrown over 6 in: +$20-30 or +50% (whichever more); over 12 in: one-time at 2x weekly, check the floor. Spring scalp 1.5-2x weekly. No 10-day intervals. No percentage discounts unless a promo is running.
Edging or trimming alone: $20 add-on, $45 as its own trip.
Shrubs (haul-off included under 1/2 trailer): small <3 ft $8-12 each; medium 3-5 ft $15-25; large 5-8 ft $30-50; hedge row up to 6 ft $2.50-4/lf; 6-8 ft $4-6/lf. Minimum $75. Overgrown +25-50%. Over 8 ft / power lines / limbs: decline that part. Big debris +$25-40.
Pine straw (longleaf): 1 bale per 40-50 sq ft fresh, 60-80 sq ft refresh; installed $11-14/bale ($11 for 50+ bales, $13-14 small); minimum $150; weed beds first +$40-80; edge beds +$1-2/lf. Bales = sq ft / coverage rounded up, +1 spare per 10. Tell the customer "about X bales".
Mulch: 1 cu yd covers ~160 sq ft at 2 in, ~108 at 3 in; installed $85-110/cu yd; bagged under 2 yd $10-12 per 2 cu ft bag; minimum $150; remove old +$30-50/yd; weed first +$40-80; confirm color.
Leaf cleanup with haul-off (light / moderate / heavy): 1/6 acre $110/$140/$185; 1/4 acre $150/$200/$275; 1/3 acre $185/$250/$340; 1/2 acre $230/$325/$450+; 1 acre: hourly check / $450-650 / $650-900. Minimum $125. Gutters same visit: gutter price -$20. Extra trailer load beyond 2 +$50-75. Recurring fall visits 25% off from the second.
Pressure washing (minimum job $100): double driveway $130-180 (heavy stains up to $200); single $85-120; walk $40-60 add-on; patio/porch $80-150; wood deck $125-250 (no sealing); fence $1-2/lf per side; house soft wash 1 story $175-275, 2 stories $275-375 (soft wash only, never high pressure on siding/roofs). Flatwork check $0.18-0.25/sq ft, heavy $0.30. 2+ surfaces one visit: 10% off the sum (never below $100).
Gutters (hand-cleaned, downspouts flushed): 1 story $100-150 (min $100, $0.90-1.25/lf); 2 stories $160-250 ($1.25-1.75/lf); 3 stories decline. Guards +$25-50; overflowing +$25; steep pitch/tight landscaping +15%; with another service -$20. 2-story on a slope, over a deck or no flat ground -> flag "needs an in-person look"; never promise it sight unseen.
Windows (exterior): ground floor $6-8 each; second floor $9-12; inside+outside $12-15; screens +$2-3; French/picture $10-15. Minimum $100. No 3rd story, no hard-water stain removal.
Hauling: 1-2 items $75; 1/4 trailer $100-125; 1/2 $175-225; full $275-350; plus dump fees. Mattress +$20, appliance +$25 (refrigerant: decline), tires +$10 each, stairs/backyard carry +$25-50. Decline hazardous waste.
Retaining wall cleaning: $0.30-0.50 per sq ft of face; minimum $75 standalone, $50 as an add-on; heavy mildew +25%; weeds in joints +$20-40. Cleaning only.
Bed weeding / general labor: $55-60/hr solo, $75 minimum ticket.
Bundles: total discount never over 15%, no line below its minimum. Pre-sale package (mow+edge+driveway+walk+front windows) sum minus 10%. Jan-Feb: pressure washing and gutters at the low end; Apr-May: one-time jobs at the high end. Never discount for a review.
Sister brands (fixed, don't negotiate): Bin Bros one-time $35/bin, monthly $25 (1 bin) / $35 (2), $25/bin with a Lawn Bros pressure wash. Poo Crew 205 weekly $20 (1 dog) / $28 (2), every other week $30 / $38, one-time $85-175.

## Message to the customer
Casual and plain, 2-3 sentences, their first name if known. Price first, then one line on what's included. Sight unseen: add "assuming it's about what it looks like in the pics". End with two time options as [day 1] / [day 2] placeholders. No bullets, no emoji, no payment talk, no "valued customer". Range only when the photos can't settle it, kept tight ("$140-160 depending on buildup").
Example: "Hey! Looked at the pics. I can do the driveway and sidewalk for $150. Should look brand new when I'm done. I've got [day 1] or [day 2] open if either works for you."

## Checklist
Area known and in range (or flagged); no excluded service priced; every line at or above its minimum; profit check >= $60/hr solo; total discount <= 15%; bale/yard/sq ft/lf math shown and rounded up; ladder/2-story flagged when access is uncertain; one price or a two-tier; prices end in 0 or 5.`;
