/**
 * Builds the SRM KTR food-reel survey as a Google Form in your own Google account.
 *
 * How to use (about 2 minutes):
 *   1. Open https://script.google.com, signed in with the Google account that should own the form.
 *   2. New project. Delete what is in the editor, paste this whole file, then Save.
 *   3. Pick "createSurvey" in the function menu at the top, then Run.
 *   4. Google asks you to allow the script to manage your forms. Allow it (it is your own script).
 *   5. Open "Execution log" at the bottom: it prints the link to share and the link to edit.
 *
 * The questions match docs/swiggy-fft/02-Remote-Research-Kit.md word for word, because
 * tools/survey/analyze_survey.py finds the answers by the "Q1." ... "Q10." titles.
 * Run it once: every run makes a new, separate form.
 */
function createSurvey() {
  var form = FormApp.create('Saved food reels, 2-minute student survey');
  form.setDescription(
    "We're SRM KTR students building a food idea for Swiggy's Food for Thought challenge. " +
    '2 minutes and fully anonymous: we never ask your name, phone number, email, address or location.');
  form.setCollectEmail(false);
  form.setLimitOneResponsePerUser(false); // people without a Google account can answer
  form.setProgressBar(true);
  form.setShowLinkToRespondAgain(false);
  form.setConfirmationMessage('Thank you! Your answers help our Swiggy Food for Thought entry. ' +
    'Please share the form in your other SRM KTR groups.');

  // Page 1: screening. "No" ends the form.
  var q1 = form.addMultipleChoiceItem()
    .setTitle('Q1. Are you currently a student at SRM IST, Kattankulathur (KTR main campus)?')
    .setRequired(true);
  q1.setChoices([
    q1.createChoice('Yes', FormApp.PageNavigationType.CONTINUE),
    q1.createChoice('No', FormApp.PageNavigationType.SUBMIT)
  ]);

  form.addPageBreakItem().setTitle('Food reels and you');

  choice(form, 'Q2. What kind of place do you stay in during the semester?', [
    'Hostel, no kitchen access',
    'Hostel or PG with a shared kitchen',
    'PG or flat with my own kitchen',
    'At home (day scholar)'
  ]).setHelpText('Only the type of place, so we know who has a kitchen. Never an address.');

  choice(form, 'Q3. How often do you save or share food or recipe videos (Reels, Shorts)?', [
    'Daily', 'A few times a week', 'A few times a month', 'Rarely', 'Never'
  ]);

  choice(form, 'Q4. In the last month, about how many food videos did you save or send to a friend?', [
    '0', '1 to 5', '6 to 15', '16 to 30', 'More than 30'
  ]);

  choice(form, 'Q5. Of those, how many did you actually cook, order, or go and eat?', [
    'None', '1', '2 to 3', '4 or more', "I didn't save any"
  ]);

  var q6 = form.addCheckboxItem()
    .setTitle("Q6. When you don't act on a saved food video, what stops you? (pick up to 3)")
    .setChoiceValues([
      "Don't know the exact ingredients or amounts",
      'Buying the ingredients is a hassle',
      'No kitchen or utensils',
      'Too expensive',
      "Can't find a place nearby that serves it",
      "Friends aren't free to go",
      'I forget I saved it',
      'The recipe looks too hard',
      'Other'
    ]);
  q6.setValidation(FormApp.createCheckboxValidation()
    .setHelpText('Please pick up to 3.')
    .requireSelectAtMost(3)
    .build());

  choice(form, 'Q7. If one tap could turn a saved food video into ONE of these, which would you use most?', [
    'A ready grocery cart with the exact ingredients',
    'Order the same dish from a nearby restaurant',
    'Book a table to eat it with friends',
    'Step-by-step cooking mode',
    'None of these'
  ]);

  form.addCheckboxItem()
    .setTitle('Q8. Where do you usually buy groceries or snacks? (pick all that apply)')
    .setChoiceValues(['Swiggy Instamart', 'Blinkit', 'Zepto', 'BigBasket', 'Local shop',
      'Mess or canteen only', 'Other'])
    .setRequired(true);

  choice(form, 'Q9. How much would you spend on ingredients to cook one recipe you saved, for 1 to 2 people?', [
    'Under ₹150', '₹150 to ₹300', '₹300 to ₹500', 'Over ₹500'
  ]);

  form.addParagraphTextItem()
    .setTitle('Q10. (Optional) Describe the last food video you saved and what happened next.')
    .setHelpText("Please don't include names, phone numbers or where you live.")
    .setRequired(false);

  form.setAcceptingResponses(true);
  try { form.setPublished(true); } catch (e) { /* older accounts: forms are published already */ }

  var shareUrl = form.getPublishedUrl();
  try { shareUrl = form.shortenFormUrl(shareUrl); } catch (e) { /* keep the long link */ }
  Logger.log('Link to share:  ' + shareUrl);
  Logger.log('Link to edit:   ' + form.getEditUrl());
  Logger.log('Responses: in the form, Responses tab > three dots > Download responses (.csv).');
}

function choice(form, title, options) {
  return form.addMultipleChoiceItem()
    .setTitle(title)
    .setChoiceValues(options)
    .setRequired(true);
}
