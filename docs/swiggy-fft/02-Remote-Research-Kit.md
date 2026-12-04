# Remote campus research kit — Team CraveCircle, SRM KTR

Everything to run the mandatory campus validation from home (5 to 14 Dec). The challenge accepts "survey, interviews, observations, small experiment, or prototype/concept test"; we do three of them. Every number in the deck comes only from what this kit collects.

Ground rules:
- Privacy first: no names, phone numbers, emails, addresses, districts or locations, in the form or in call notes. The form only asks what kind of place someone stays in (hostel, PG, home), to know who has a kitchen. Call notes use a first name only with permission, otherwise "Student 1, 2, 3".
- Only real responses. Never add, edit or invent answers. Keep the raw Google Forms export (CSV) as proof.
- Only SRM KTR students count. The first question screens everyone else out, and the analysis drops them.
- Report the real sample size on the slide ("n = 47 SRM KTR students, 5 to 12 Dec 2026"). A small honest sample is fine; judges distrust round, perfect numbers.

---

## 1. The survey (Google Forms, about 2 minutes)

Create at forms.google.com. Settings: do not collect email addresses (Settings > Responses > Collect email addresses: Do not collect), one response per person off (so people without Google accounts can answer), show progress bar on.

**Title:** Saved food reels, 2-minute student survey
**Description:** We're SRM KTR students building a food idea for Swiggy's Food for Thought challenge. 2 minutes and fully anonymous: we never ask your name, phone number, email, address or location.

Paste these questions exactly (the analysis script finds them by these words):

**Q1. Are you currently a student at SRM IST, Kattankulathur (KTR main campus)?** (Multiple choice, required)
- Yes
- No
(Section setting: if "No", go to "Submit form".)

**Q2. What kind of place do you stay in during the semester?** (Multiple choice, required. Only the type of stay, to know who has a kitchen; never an address.)
- Hostel, no kitchen access
- Hostel or PG with a shared kitchen
- PG or flat with my own kitchen
- At home (day scholar)

**Q3. How often do you save or share food or recipe videos (Reels, Shorts)?** (Multiple choice, required)
- Daily
- A few times a week
- A few times a month
- Rarely
- Never

**Q4. In the last month, about how many food videos did you save or send to a friend?** (Multiple choice, required)
- 0
- 1 to 5
- 6 to 15
- 16 to 30
- More than 30

**Q5. Of those, how many did you actually cook, order, or go and eat?** (Multiple choice, required)
- None
- 1
- 2 to 3
- 4 or more
- I didn't save any

**Q6. When you don't act on a saved food video, what stops you? (pick up to 3)** (Checkboxes, limit 3: Response validation > Select at most > 3)
- Don't know the exact ingredients or amounts
- Buying the ingredients is a hassle
- No kitchen or utensils
- Too expensive
- Can't find a place nearby that serves it
- Friends aren't free to go
- I forget I saved it
- The recipe looks too hard
- Other

**Q7. If one tap could turn a saved food video into ONE of these, which would you use most?** (Multiple choice, required)
- A ready grocery cart with the exact ingredients
- Order the same dish from a nearby restaurant
- Book a table to eat it with friends
- Step-by-step cooking mode
- None of these

**Q8. Where do you usually buy groceries or snacks? (pick all that apply)** (Checkboxes, required)
- Swiggy Instamart
- Blinkit
- Zepto
- BigBasket
- Local shop
- Mess or canteen only
- Other

**Q9. How much would you spend on ingredients to cook one recipe you saved, for 1 to 2 people?** (Multiple choice, required)
- Under ₹150
- ₹150 to ₹300
- ₹300 to ₹500
- Over ₹500

**Q10. (Optional) Describe the last food video you saved and what happened next.** (Paragraph)

When done: Responses tab > three dots > Download responses (.csv). Put the file in `docs/swiggy-fft/research/` (not committed) and run the analysis script (section 5).

---

## 2. WhatsApp messages

**For class, batch, hostel and club groups** (post once, then the reminder 2 days later):

> Hey everyone! I'm Aditya from SRM KTR. My team is building a food idea for Swiggy's Food for Thought challenge and we need SRM KTR students' honest answers. 2 minutes, fully anonymous: no name, number, email or address asked.
> [form link]
> Would mean a lot if you fill it and share it in your other groups 🙏

**Reminder (day 3):**

> Quick reminder: our 2-min SRM food survey closes on 12 Dec. [N] of you have filled it already, thank you! If you haven't yet: [form link]

**Personal message to friends** (gets far more answers than groups):

> Hey [name], small favour. Could you fill this 2-min anonymous survey for our Swiggy challenge entry? It's about saved food reels. And if you can forward it to your hostel/class group, even better. [form link]

Tips: post in the evening (8 to 10 pm), ask 5 friends from different years and departments to forward it, and share the running count in the reminder (only the real count).

---

## 3. Call interviews (5 to 8 people, 5 to 10 minutes each, WhatsApp video or phone)

Pick a mix: hostel without kitchen, PG with kitchen, day scholar, someone who cooks a lot, someone who never cooks.

Opening: "Thanks for the time! It's for our Swiggy challenge entry. No right or wrong answers, and I won't note your name, number or where you stay. Can I quote a few of your words on our slides, with only your first name or anonymously?"

1. Open Instagram > Saved. Roughly how many food reels are there? How many have you actually made or eaten? (Write both numbers down.)
2. Show me the last food reel you saved. Why did you save it?
3. What happened after that? Walk me through it.
4. What would have had to be easier for you to actually make it or eat it?
5. (Share your screen and show the CraveCircle demo: reel to recipe to grocery list to Swiggy cart.) What would you do on this screen? Anything confusing?
6. Would you order this cart today? What would stop you?

Write short quotes word for word. One or two go on the Insight slide.

Notes table (fill one row per call):

| Student # | Type of stay | Saved food reels | Acted on | Best quote | Would order the cart? |
|---|---|---|---|---|---|
| 1 | | | | | |

---

## 4. Friend test of the prototype (strongest evidence, over video call)

1. Ask 10 to 15 SRM KTR friends to send you one food reel they saved.
2. On a video call, share your phone screen and turn their reel into a recipe and grocery list in CraveCircle, then show the Swiggy cart for it.
3. Write down for each person: would they order this cart (yes / no / maybe), the cart value, and the time from pasting the reel to the cart being ready (use the phone's stopwatch).

Report as: "X of Y SRM KTR students said they would order the cart; median reel-to-cart time Z seconds."

| # | Reel (dish) | Cart value (₹) | Reel to cart (s) | Would order? | Comment |
|---|---|---|---|---|---|
| 1 | | | | | |

---

## 5. Turning the answers into the deck's numbers

```bash
python3 tools/survey/analyze_survey.py docs/swiggy-fft/research/responses.csv
```

It keeps SRM KTR answers only and writes `docs/swiggy-fft/research/summary.md`, with the headline numbers below and charts if matplotlib is installed. Copy the numbers into the results log in [[01-Campus-Survey]].

Headline numbers it produces:
- How many save food videos weekly or more (Q3)
- The save-to-plate gap: saved in the last month vs acted on (Q4 vs Q5)
- Top 3 blockers (Q6), which become the Campus Insight slide
- Preferred one-tap action, overall and by living situation (Q7 x Q2)
- Instamart use vs others (Q8) and recipe budget (Q9)

## 6. Timeline

| Date | Do |
|---|---|
| 5 Dec | Make the Google Form, test it yourself, then delete your test response |
| 5 to 6 Dec | Post in groups, message 20 friends personally |
| 7 to 10 Dec | Calls (section 3) and friend test (section 4), 2 to 3 a day |
| 8 Dec | Reminder in groups |
| 12 Dec | Close the form, download the CSV |
| 13 to 14 Dec | Run the analysis, fill the results log, pick quotes |
