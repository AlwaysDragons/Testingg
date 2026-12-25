import Foundation

/// The Lawn Bros season plan (the `SEASON` array in the web admin's app.js), bundled as data.
/// Done flags are local to this phone, like the web admin's `lb2_tasks_done`.
/// A task linked to a reminder takes that reminder's date (`SeasonLinkDates`), so both show one date.
extension LBSeasonTask {
    /// The plan with linked reminders' dates applied, in date order.
    static var all: [LBSeasonTask] { SeasonLinkDates.applied(plan) }

    /// The plan exactly as written.
    static let plan: [LBSeasonTask] = [
        LBSeasonTask(date: "2026-11-19", brand: "Lawn Bros", title: "Upload the Lawn Bros site", detail: "One upload covers the Oct 26, Nov 9 and Nov 17 updates. Then flip REQUIRE_ADMIN_LOGIN to true and deploy a new Apps Script version. The live site still shows the old number and $10/mo bins."),
        LBSeasonTask(date: "2026-11-19", brand: "All brands", title: "Get 2 Google Voice numbers", detail: "One for Bin Bros, one for Poo Crew 205, forwarding to your cell. Put them in both brand files and rebuild. All 3 brands share (205) 218-9881 right now."),
        LBSeasonTask(date: "2026-11-20", brand: "All brands", title: "Domains + upload both sites", detail: "binbros205.com and poocrew205.com on IONOS, own folders, free SSL, upload the rebuilt zips."),
        LBSeasonTask(date: "2026-11-21", brand: "All brands", title: "Test a booking on all 3 sites", detail: "Name it TEST. Check the email alert and the Quotes sheet row, then delete them."),
        LBSeasonTask(date: "2026-11-22", brand: "Lawn Bros", title: "Sign into IONOS so Claude can upload", detail: "Claude uploads the admin scraper-status update and the review-star fix (homepage, About, 5 blog posts), deletes the old _old_20261121 folders and deploy zips, then asks Google to re-check Review snippets."),
        LBSeasonTask(date: "2026-11-22", brand: "All brands", title: "Sign into Facebook in Chrome", detail: "Facebook and Business Suite are signed out in Chrome on the PC, so the Facebook auto-posts and pressure-washing posts will skip until you log in (and tick 'stay logged in')."),
        LBSeasonTask(date: "2026-11-23", brand: "Lawn Bros", title: "Review backlog text", detail: "Text every past Lawn Bros customer the review link before Thanksgiving. You have 2 reviews; aim for 10 by Dec 31."),
        LBSeasonTask(date: "2026-11-23", brand: "All brands", title: "Order gear, magnets, shirts", detail: "Must-have items from TOOLS-AND-SUPPLIES.md. Magnet and hanger designs are ready in the Print & Ad Kit; put the new numbers on them first."),
        LBSeasonTask(date: "2026-11-24", brand: "All brands", title: "Search Console", detail: "Verify both new domains, submit sitemap.xml, request indexing on home, pricing and Birmingham 35242."),
        LBSeasonTask(date: "2026-11-24", brand: "All brands", title: "Verify Bin Bros + Poo Crew on Google", detail: "business.google.com shows both as 'Verification required'. Lawn Bros is verified. Until they're verified, the Google auto-post only posts for Lawn Bros."),
        LBSeasonTask(date: "2026-11-30", brand: "All brands", title: "Insurance, license, trade names", detail: "Call your agent about bin cleaning and pet waste coverage. Register Bin Bros and Poo Crew 205 as trade names."),
        LBSeasonTask(date: "2026-12-01", brand: "All brands", title: "Import the 3 ad campaigns", detail: "ALL-3-CAMPAIGNS.csv into Google Ads Editor, create conversions, paste the 3 labels, rebuild and re-upload."),
        LBSeasonTask(date: "2026-12-03", brand: "All brands", title: "Turn on ads", detail: "After a test conversion fires: Lawn Bros $8/day, Poo Crew $7/day, Bin Bros $3/day."),
        LBSeasonTask(date: "2026-12-05", brand: "All brands", title: "Business Profiles for Bin + Poo", detail: "Create both with the new numbers. Record the verification video once the magnets arrive."),
        LBSeasonTask(date: "2026-12-08", brand: "Poo Crew 205", title: "Poo Crew offer to Lawn Bros customers", detail: "Text the list: 15% off the first month of weekly scooping."),
        LBSeasonTask(date: "2026-12-10", brand: "All brands", title: "Free listings x2 brands", detail: "Apple Business Connect, Bing Places, Nextdoor, Facebook, Instagram, Yelp. Same name, phone and site on each."),
        LBSeasonTask(date: "2026-12-15", brand: "Lawn Bros", title: "Pause Leaf Removal + Pine Straw ads", detail: "Keep Gutters, Pressure Washing and Brand running through winter."),
        LBSeasonTask(date: "2026-12-15", brand: "Bin Bros", title: "Bin Bros offer to Lawn Bros customers", detail: "Text the list: first month $20, then 10% off any plan."),
        LBSeasonTask(date: "2026-12-28", brand: "Bin Bros", title: "Post-holiday bin reset push", detail: "Holiday trash overload. GBP post, Nextdoor and Facebook groups: one-time clean $35."),
        LBSeasonTask(date: "2027-01-04", brand: "Lawn Bros", title: "Set 2027 prices", detail: "Raise mowing for new customers. Returning customers keep 2026 pricing if they confirm by Feb 28."),
        LBSeasonTask(date: "2027-01-05", brand: "Lawn Bros", title: "Winter pressure-wash promo", detail: "Jan is slow for everyone: lead with driveways and gutters on GBP and Nextdoor."),
        LBSeasonTask(date: "2027-01-06", brand: "Lawn Bros", title: "Fix print and ad files", detail: "Door hanger, EDDM flyer and the 5 ad images still say (205) 401-5892. Re-export with 218-9881 and a spring offer."),
        LBSeasonTask(date: "2027-01-11", brand: "Lawn Bros", title: "\"Lock in your 2027 spot\" text", detail: "Every 2026 mowing customer. Same day of the week, same price, confirm by Feb 28."),
        LBSeasonTask(date: "2027-01-13", brand: "Lawn Bros", title: "Realtor outreach", detail: "Email the 10 busiest Hoover / 280 agents the /listing-ready page. Spring listings start in Feb."),
        LBSeasonTask(date: "2027-01-18", brand: "Lawn Bros", title: "Equipment service", detail: "Blades sharpened, oil, filters, belts, trimmer line, tires, washer tune-up. Done before Feb."),
        LBSeasonTask(date: "2027-01-20", brand: "Lawn Bros", title: "Share the mowing-cost blog post", detail: "Already written and in your site folder. Post the link on Facebook, Nextdoor and GBP."),
        LBSeasonTask(date: "2027-01-25", brand: "All brands", title: "Monthly ads review", detail: "Any campaign with 15+ conversions in 30 days moves to Maximize conversions."),
        LBSeasonTask(date: "2027-02-01", brand: "Lawn Bros", title: "Spring early-bird posts", detail: "GBP, Nextdoor, Facebook groups: book weekly mowing before routes fill. Re-enable Pine Straw ads."),
        LBSeasonTask(date: "2027-02-03", brand: "Lawn Bros", title: "Share the scalping blog post", detail: "Already written. Share it again the week of Mar 22 when people start searching."),
        LBSeasonTask(date: "2027-02-08", brand: "Lawn Bros", title: "Order print", detail: "500 Lawn Bros door hangers, 25 yard signs, 1,000 EDDM postcards. All designed in the Print & Ad Kit."),
        LBSeasonTask(date: "2027-02-15", brand: "Lawn Bros", title: "Turn on Lawn Mowing ads", detail: "$10/day. People shop for a crew 2-4 weeks before the first cut."),
        LBSeasonTask(date: "2027-02-16", brand: "Lawn Bros", title: "EDDM drop", detail: "Best carrier routes in 35242 and 35226. Lands around Feb 23."),
        LBSeasonTask(date: "2027-02-20", brand: "Poo Crew 205", title: "Spring yard reset campaign", detail: "Winter buildup is at its worst. One-time cleanups $85-$175, then offer weekly."),
        LBSeasonTask(date: "2027-02-27", brand: "All brands", title: "Door-hang blitz", detail: "Saturday: 8 houses around each of your top 10 customers, with Bin + Poo hangers too."),
        LBSeasonTask(date: "2027-02-28", brand: "Lawn Bros", title: "Lock-in deadline + crew plan", detail: "Count confirmed routes, set route days, confirm your helper's schedule."),
        LBSeasonTask(date: "2027-03-01", brand: "Lawn Bros", title: "Lawn Bros ads to $12/day", detail: "Peak mowing sign-ups run through May."),
        LBSeasonTask(date: "2027-03-08", brand: "Poo Crew 205", title: "Spring reset push #2", detail: "Upsell every one-time cleanup into weekly service on the spot."),
        LBSeasonTask(date: "2027-03-15", brand: "Lawn Bros", title: "Spring cleanups + door hangers every job", detail: "8 houses around every yard you finish, with a handwritten line."),
        LBSeasonTask(date: "2027-03-23", brand: "Lawn Bros", title: "Scalp + first mows window", detail: "Late March to early April, after the last hard frost. Bermuda greens up mid to late April. Photo every first cut."),
        LBSeasonTask(date: "2027-03-31", brand: "All brands", title: "Q1 scorecard", detail: "Reviews, recurring customers and cost per booked customer, by brand."),
        LBSeasonTask(date: "2027-04-01", brand: "Bin Bros", title: "Bin Bros ads to $5/day", detail: "Bin searches climb into the May-Sept peak."),
        LBSeasonTask(date: "2027-04-05", brand: "Bin Bros", title: "Film bin before/afters", detail: "Vertical, 15 seconds. They become your Reels and GBP photos."),
        LBSeasonTask(date: "2027-04-12", brand: "Lawn Bros", title: "Pine straw + mulch to every mow customer", detail: "Easiest upsell of the spring."),
        LBSeasonTask(date: "2027-05-01", brand: "Bin Bros", title: "Bin Bros to $7/day if it pays", detail: "Only if cost per booked bin customer is under $40."),
        LBSeasonTask(date: "2027-05-03", brand: "Bin Bros", title: "Summer bin text to all customers", detail: "Heat plus trash means maggots. Monthly plan, first month $20."),
        LBSeasonTask(date: "2027-05-31", brand: "All brands", title: "Season checkpoint", detail: "25 Lawn Bros reviews, 10 per new brand. Decide on a second washer or more help."),
    ]
}
