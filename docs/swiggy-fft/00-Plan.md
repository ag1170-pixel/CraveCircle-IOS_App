# Swiggy Food for Thought 2.0 — CraveCircle entry plan

Team: CraveCircle. Registration closes 7 Dec 2026 (team members locked after that). Submission deadline 22 Dec 2026, 11:59 pm IST. Round 1 result 31 Dec. Finale 15 Jan 2027.
Official site: https://www.foodforthoughtchallenge.in/ · Submission form: https://tally.so/r/o9RLeO

## The pitch (one idea)

**From saved reel to your plate.** Students save food reels all the time but almost never turn them into a meal. CraveCircle turns any reel into a recipe and grocery list, then one tap builds a real **Swiggy Instamart** cart. No kitchen? Order the same dish nearby on **Swiggy Food**. Eating with friends? Book it on **Dineout** with your Circle.

Why Swiggy: new, intent-rich Instamart baskets from campus; a daily habit that starts in Instagram and ends in Swiggy; AI + Swiggy MCP doing exactly what the brief asks.

## How it is scored (official)

- Business case PDF, max 5 slides — 70%: Campus Insight · Proposed Solution · User Journey & Experience · Business Impact · Execution Plan (pilot, cost, dependencies, risks, metrics). Judged on insight strength, solution quality, business impact, feasibility, scalability.
- Prototype video link — 30%: working or simulated prototype; core user journey; use of Swiggy MCP capabilities; feasibility.
- Campus validation is mandatory (survey / interviews / experiment).
- Prototype must not be posted publicly without Swiggy's approval: use an unlisted / restricted link.

## Lessons from last year

- Winner IIM Lucknow, runner-up IIM Indore (2,600+ entries). Judges: innovation, growth impact, feasibility, cost-effectiveness; "data-driven thinking with disruptive imagination".
- Losing pattern seen in a published non-finalist deck: four separate ideas, desk statistics only, Figma mock-up.
- So: one idea, our own campus numbers on every claim, a demo that really works, honest unit economics.

## Work plan

| # | Task | Owner | Due |
|---|---|---|---|
| 1 | Confirm team members on the registration (same college, before 7 Dec) | Aditya | 6 Dec |
| 2 | Run survey + interviews + experiment ([[01-Campus-Survey]]) | Team | 14 Dec |
| 3 | Swiggy bridge on the Mac: OAuth (your own Swiggy login) -> Instamart search_products -> update_cart -> get_cart. Stops before checkout. Demo mode fallback. | Claude | 10 Dec |
| 4 | App: "Order on Instamart" from grocery list + "Order it nearby" (Food search_menu) + "Eat it with your Circle" (Dineout search) | Claude | 12 Dec |
| 5 | Record 2–3 min demo video in the simulator; upload unlisted | Claude + Aditya | 16 Dec |
| 6 | 5-slide deck PDF built on the real survey numbers | Claude + team | 19 Dec |
| 7 | Rule check, then Aditya submits the form | Aditya | 20 Dec |

## Swiggy MCP notes

- Servers: mcp.swiggy.com/food, /im (Instamart), /dineout. OAuth 2.1 + PKCE, dynamic client registration, phone + OTP login by the user, localhost redirect allowed for development. Production is invite-only (apply at mcp.swiggy.com/builders/access).
- Instamart flow: get_addresses -> search_products -> update_cart (replaces whole cart; items {spinId, skuId, quantity}) -> get_cart (bill breakdown). Rs 99 minimum. We never call checkout.

## Form fields (draft)

- Team Name: CraveCircle
- Team leader name / email / phone: as already filled (must match registration)
- Prototype Submission Link: unlisted video link (task 5)
- Upload file: the 5-slide business case PDF (task 6)
