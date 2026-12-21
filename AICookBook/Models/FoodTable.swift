//
//  FoodTable.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  What the nutrition estimate knows about foods, per 100 g AS BOUGHT (raw rice, dry dal, raw
//  meat), because that is what an ingredient list weighs. Figures follow IFCT 2017 (Indian foods)
//  and USDA SR Legacy, rounded.
//
//  A line is matched on whole words, never on part of one: "egg" is not in "eggplant", "oil" is
//  not in "boiled". The longest name wins ("peanut butter" over "butter"); between equals the last
//  one does, since the last word names the food ("rice vinegar" is a vinegar).
//

import Foundation

struct Food {
    enum Kind {
        case plain, meat, grain, seasoning, fat
        /// Kidney, black, white beans under their English names: from a can, so cooked, unless the
        /// line says dried or soaked. Rajma and chana in an Indian recipe are bought dry (`grain`).
        case bean
    }
    let kcal, carbs, protein, fat: Double
    let cup: Double?        // grams in a US cup
    let piece: Double?      // grams of one, medium
    let kind: Kind
    /// What cooking does to 100 g (rice takes up water, chicken loses it). Nil: no real change.
    let cooked: Double?
}

enum FoodTable {
    /// names , … | kcal carbs protein fat | cup g | piece g | kind | cooked factor   ("-" = none)
    private static let rows = """
    water, ice, ice cube, soda water, tea bag, tea, coffee, espresso, salt, black salt, rock salt, sea salt, baking soda, baking powder, cream tartar, food colour, food color, silver foil, silver leaf, rose petal, charcoal | 0 0 0 0 | 236.6 | 2 | seasoning | -
    spice, masala, garam masala, seasoning, pepper, black pepper, white pepper, cayenne pepper, peppercorn, red pepper flake, pepper flake, chili flake, paprika, cumin, cumin seed, cumin powder, jeera, shahi jeera, turmeric, turmeric powder, haldi, chili powder, red chili powder, kashmiri chili powder, kashmiri red chili powder, chipotle powder, degi mirch, coriander powder, coriander seed, ground coriander, cardamom powder, cinnamon, cinnamon powder, nutmeg, mace, saffron, asafoetida, hing, ajwain, carom seed, fennel seed, fennel seed powder, fennel powder, fenugreek seed, kasuri methi, dried fenugreek leaf, mustard seed, nigella seed, onion seed, kalonji, garlic powder, onion powder, ginger powder, ground ginger, dry mustard, dried mustard, mustard powder, celery salt, oregano, dried oregano, dried basil, dried parsley, dried parsley flake, dried thyme, thyme, rosemary, sage, dried dill weed, marjoram, tarragon, amchur, dry mango powder, sumac, zaatar, za atar, curry powder, rasam powder, sambar powder, chaat masala, pomegranate seed powder, bagel seasoning, togarashi, stone flower, kudampuli, five spice, allspice | 300 55 12 9 | 105 | 2 | seasoning | -
    clove, whole clove | 274 66 6 13 | 105 | 0.1 | seasoning | -
    bay leaf, curry leaf | 100 19 6 1 | 20 | 0.2 | seasoning | -
    cardamom, green cardamom, cardamom pod, green cardamom pod | 311 68 11 7 | 95 | 0.3 | seasoning | -
    black cardamom, black cardamom pod, star anise | 311 60 11 7 | 95 | 1 | seasoning | -
    cinnamon stick | 247 81 4 1 | 125 | 3 | seasoning | -
    dried red chili, dry red chili, dried chili, guajillo chili, ancho chili, dried guajillo chili, dried ancho chili | 320 56 12 8 | 40 | 1 | seasoning | -
    green chili, chili, red chili, bird s eye chili, jalapeno, jalapeno pepper, chipotle pepper, serrano | 35 7 1.8 0.4 | 90 | 5 | seasoning | -
    coriander, coriander leaf, cilantro, cilantro leaf, parsley, parsley leaf, mint, mint leaf, basil, basil leaf, dill, chive, herb, microgreen, pea shoot, thyme leaf, basil ribbon | 30 4 2.8 0.6 | 25 | 0.5 | seasoning | -
    lemon zest, orange zest, zest | 47 16 1.5 0.3 | 96 | 2 | seasoning | -
    vanilla, vanilla extract, vanilla bean paste, vanilla essence, rose water, kewra water, liquid smoke | 100 5 0 0 | 210 | 4 | seasoning | -
    vinegar, rice vinegar, balsamic vinegar | 25 1 0 0 | 239 | 15 | seasoning | -
    lemon juice, lime juice, pickle juice, jalapeno juice | 23 7 0.4 0.2 | 244 | 15 | seasoning | -
    soy sauce, dark soy sauce, light soy sauce, tamari, fish sauce, worcestershire sauce | 55 6 7 0.2 | 255 | 15 | seasoning | -
    hot sauce, chili sauce, sriracha, adobo sauce | 60 12 1.5 0.6 | 245 | 10 | seasoning | -
    oyster sauce, hoisin sauce, sweet soy sauce, barbecue sauce, bbq sauce, teriyaki sauce, ketchup, tomato ketchup, sweet chili sauce, pad thai sauce, paad thai sauce, chutney, date chutney, tamarind chutney, chili garlic chutney, gochujang, gochujang paste, chili paste | 160 36 2 0.8 | 270 | 15 | seasoning | -
    green chutney, mint chutney, salsa | 40 7 1.8 0.6 | 240 | 15 | seasoning | -
    coconut chutney | 200 9 4 17 | 240 | 30 | seasoning | -
    mustard, dijon mustard, harissa, harissa paste, curry paste, miso, miso paste | 110 12 5 5 | 250 | 10 | seasoning | -
    sauce, spaghetti sauce, tomato sauce, pasta sauce, marinara | 55 9 1.6 1.4 | 250 | 30 | plain | -
    broth, stock, chicken broth, chicken stock, vegetable broth, vegetable stock, beef broth, bone broth, dashi, bouillon, dashi broth | 7 0.6 0.8 0.2 | 240 | 240 | plain | -
    mushroom soup, celery soup, chicken soup | 85 7 1.5 6 | 245 | 300 | plain | -
    wine, red wine, white wine, rice wine, sake, mirin, rum, amaretto, beer | 90 4 0.1 0 | 236 | 30 | plain | -

    oil, olive oil, vegetable oil, mustard oil, sesame oil, coconut oil, canola oil, sunflower oil, chili oil, lard, shortening, crisco | 884 0 0 100 | 218 | 14 | fat | -
    ghee | 900 0 0 100 | 210 | 14 | fat | -
    butter, unsalted butter, white butter | 717 0.1 0.9 81 | 227 | 14 | fat | -
    margarine, oleo | 717 0.7 0.2 80 | 227 | 14 | fat | -
    mayonnaise, mayo | 680 0.6 1 75 | 220 | 15 | fat | -

    milk, whole milk, cow milk | 62 4.8 3.2 3.3 | 240 | - | plain | -
    skim milk, nonfat milk, skimmed milk | 35 5 3.4 0.1 | 245 | - | plain | -
    buttermilk, chaas | 40 4.8 3.3 0.9 | 245 | - | plain | -
    almond milk | 15 0.6 0.5 1.2 | 240 | - | plain | -
    oat milk, soy milk | 47 5.5 2 1.8 | 240 | - | plain | -
    coconut milk, thick coconut milk | 215 4 2.2 21 | 240 | - | plain | -
    thin coconut milk | 90 2 1 9 | 240 | - | plain | -
    coconut cream | 330 6.6 3.6 34 | 240 | - | plain | -
    coconut water | 19 3.7 0.7 0.2 | 240 | 240 | plain | -
    condensed milk, milkmaid | 321 54 8 8.7 | 306 | - | plain | -
    evaporated milk | 134 10 6.8 7.6 | 252 | - | plain | -
    milk powder | 496 38 26 27 | 128 | - | plain | -
    khoya, mawa, khoya mawa | 390 24 18 25 | 200 | - | plain | -
    curd, yogurt, plain yogurt, dahi, sweet yogurt | 62 4.7 3.5 3.3 | 245 | - | plain | -
    nonfat yogurt, plain nonfat yogurt, low fat yogurt | 56 7.7 5.7 0.2 | 245 | - | plain | -
    greek yogurt, hung curd | 97 4 9 5 | 245 | - | plain | -
    non fat greek yogurt, nonfat greek yogurt | 59 3.6 10 0.4 | 245 | - | plain | -
    cream, heavy cream, whipping cream, heavy whipping cream, whipped cream | 340 2.8 2.8 36 | 238 | 15 | plain | -
    fresh cream, malai, light cream, cooking cream | 245 4 2.7 25 | 240 | 15 | plain | -
    half and half, half and half cream | 131 4.3 3.1 11.5 | 242 | 15 | plain | -
    sour cream | 198 4.6 2.4 19 | 230 | 15 | plain | -
    ice cream, vanilla ice cream | 207 24 3.5 11 | 132 | 66 | plain | -
    paneer, paneer cube, cottage cheese, chenna, paneer chenna | 268 3.5 18.5 20 | 150 | 20 | plain | -
    tofu | 120 3 13 7 | 250 | 20 | plain | -
    cheese, cheddar, cheddar cheese, jack cheese, monterey jack, monterey jack cheese, gruyere, gruyere cheese, oaxaca, american cheese, taco cheese, processed cheese, process american cheese | 390 3 24 31 | 113 | 21 | plain | -
    mozzarella, mozzarella cheese, buffalo mozzarella | 290 2.5 22 22 | 113 | 21 | plain | -
    parmesan, parmesan cheese, parmigiano reggiano, parmigiano, romano cheese, pecorino, nutritional yeast | 400 8 36 26 | 100 | 10 | plain | -
    feta, feta cheese | 265 4 14 21 | 150 | 28 | plain | -
    ricotta, ricotta cheese | 160 4 11 12 | 246 | - | plain | -
    cream cheese | 342 5 6 34 | 232 | 15 | plain | -
    mascarpone, mascarpone cheese | 430 4 5 44 | 238 | 15 | plain | -

    egg, whole egg | 143 0.7 12.6 9.5 | 243 | 50 | plain | -
    egg white | 52 0.7 10.9 0.2 | 243 | 33 | plain | -
    egg yolk | 322 3.6 15.9 26.5 | 243 | 17 | plain | -

    chicken, chicken curry cut, chicken piece | 130 0 20.5 5 | 140 | 120 | meat | 1.35
    chicken breast, chicken tenderloin, chicken fillet | 120 0 22.5 2.6 | 140 | 175 | meat | 1.35
    chicken thigh, chicken leg, drumstick chicken | 135 0 19 6.5 | 140 | 110 | meat | 1.35
    chicken drumstick | 150 0 18.5 8.5 | 140 | 100 | meat | 1.35
    chicken wing, chicken party wing, party wing | 195 0 18 13.5 | 140 | 60 | meat | 1.3
    ground chicken, chicken mince, chicken keema, minced chicken | 143 0 17.5 8 | 225 | - | meat | 1.35
    turkey, ground turkey | 140 0 20 7 | 225 | - | meat | 1.3
    mutton, goat, goat meat, mutton piece | 140 0 20.5 6.5 | 140 | 40 | meat | 1.4
    lamb, lamb leg | 230 0 17.5 17.5 | 140 | 40 | meat | 1.25
    keema, qeema, mutton keema, mutton mince, lamb mince, ground lamb, mince | 205 0 18.5 14.5 | 225 | - | meat | 1.25
    beef, ground beef, beef chuck, beef chuck roast, beef stew meat, minced beef | 230 0 18.5 17 | 225 | - | meat | 1.2
    lean ground beef, lean beef | 175 0 20 10 | 225 | - | meat | 1.2
    steak, sirloin, sirloin steak, round steak, beef sirloin, ribeye | 200 0 21 12.5 | 225 | 250 | meat | 1.25
    pork, pork butt, pork shoulder, ground pork | 215 0 18 15.5 | 225 | - | meat | 1.25
    pork rib, back rib, pork back rib | 277 0 15.5 23.5 | - | - | meat | 1.25
    bacon, pancetta | 417 1.3 12.6 40 | 220 | 28 | meat | 1.25
    ham, prosciutto | 145 2 21 6 | 140 | 28 | meat | -
    sausage, italian sausage, chorizo, pepperoni, salami | 310 2 15 27 | 150 | 80 | meat | -
    fish, fish fillet, kingfish, seer fish, seer fish steak, basa, tilapia, cod, rohu, pomfret, fish steak | 110 0 20 3 | 150 | 150 | meat | 1.25
    salmon, salmon fillet | 200 0 20.5 13 | 150 | 170 | meat | 1.15
    tuna, canned tuna | 116 0 25 1 | 150 | 140 | meat | -
    prawn, shrimp, jumbo shrimp | 85 0.5 20 0.6 | 145 | 14 | meat | 1.15
    crab, squid, clam, mussel, scallop | 85 3 16 1 | 150 | 15 | meat | -
    anchovy, anchovy fillet | 210 0 29 10 | - | 4 | seasoning | -

    rice, basmati, basmati rice, jasmine rice, arborio rice, white rice, long grain rice, parboiled rice, brown rice, idli rice, dosa rice | 356 78 7.5 0.6 | 185 | - | grain | 0.365
    poha, flattened rice, rice flake, puffed rice, murmura | 354 77 7.4 1.1 | 65 | - | grain | -
    rice flour | 366 80 6 1.4 | 158 | - | grain | -
    quinoa, millet, bulgur, couscous, bajra, jowar, ragi, barley | 360 68 12 3.5 | 175 | - | grain | 0.34
    oat, rolled oat, oatmeal | 380 67 13 7 | 85 | - | grain | 0.18
    granola, muesli | 450 62 11 18 | 110 | - | grain | -
    pasta, spaghetti, macaroni, elbow macaroni, penne, rigatoni, fusilli, fettuccine, angel hair, lasagna, lasagna noodle, lasagna sheet, ditalini, campanelle, noodle, egg noodle, udon, vermicelli, semiya, soba | 365 73 12.5 1.7 | 100 | - | grain | 0.43
    udon noodle | 130 26 3.5 0.6 | 160 | 200 | grain | -
    rice noodle, rice vermicelli, rice vermicelli noodle, glass noodle | 360 82 6 0.6 | 90 | - | grain | 0.31
    ramen, ramen noodle, instant noodle, maggi | 440 62 10 17 | 60 | 80 | grain | 0.4
    gnocchi, potato gnocchi | 150 32 4 0.6 | 150 | - | grain | -
    atta, wheat flour, whole wheat flour, flour whole wheat | 335 70 11.5 1.8 | 120 | - | grain | -
    flour, all purpose flour, plain flour, maida, cake flour, bread flour, self raising flour, refined flour | 358 75 10.3 1 | 120 | - | grain | -
    besan, gram flour, chickpea flour, roasted gram flour | 375 58 21.5 6.5 | 92 | - | grain | -
    cornstarch, corn flour, cornflour, corn starch, arrowroot, tapioca starch, custard powder | 381 91 0.3 0.1 | 125 | - | grain | -
    semolina, sooji, suji, rava, fine semolina, cornmeal, polenta | 358 73 11.5 1.1 | 167 | - | grain | -
    almond flour | 590 20 21 51 | 96 | - | grain | -
    bread, white bread, toast, sandwich bread, thick bread, sourdough, sourdough bread, baguette, french baguette, french bread, garlic bread | 265 50 9 3.2 | 45 | 30 | grain | -
    bun, brioche, brioche bun, pav, pav roll, dinner roll, burger bun, hot dog bun, croissant | 295 50 9.5 6 | - | 50 | grain | -
    breadcrumb, seasoned breadcrumb, panko, crouton, flavored crouton | 390 72 13 5.3 | 90 | - | grain | -
    roti, chapati, phulka | 300 50 10 6 | - | 40 | grain | -
    paratha, naan, puri, kulcha | 320 47 8 11 | - | 80 | grain | -
    tortilla, flour tortilla, wrap | 305 50 8 8 | - | 45 | grain | -
    corn tortilla | 218 45 5.7 2.9 | - | 26 | grain | -
    pizza dough, pizza dough ball, pizza base | 265 50 8 3.5 | - | 250 | grain | -
    pie crust, puff pastry, pastry sheet, phyllo | 480 48 6 30 | - | 180 | grain | -
    gyoza wrapper, wonton wrapper, spring roll sheet, rice paper, rice paper sheet | 300 62 9 1 | - | 8 | grain | -
    biscuit, cookie, ladyfinger, savoiardi, savoiardi ladyfinger, digestive biscuit | 430 68 8 14 | 90 | 10 | grain | -
    corn chip, potato chip, tortilla chip, nacho, sev, papdi, nylon sev | 530 54 9 31 | 40 | 2 | grain | -
    papad | 340 55 24 2 | - | 10 | grain | -
    samosa | 280 32 5 15 | - | 80 | plain | -

    dal, toor dal, tur dal, arhar dal, moong dal, mung dal, masoor dal, urad dal, black urad dal, red gram dal, green gram dal, lentil, red lentil, green lentil, sambar dal | 325 53 23.5 1.4 | 195 | - | grain | 0.35
    chana dal, bengal gram dal, split chickpea | 335 50 21.5 5.3 | 195 | - | grain | 0.37
    rajma, lobia, black eyed pea | 335 58 22 1.4 | 185 | - | grain | 0.38
    kidney bean, black bean, pinto bean, white bean, cannellini bean, lima bean, chili bean, borlotti bean | 335 58 22 1.4 | 185 | - | bean | 0.38
    chana, chole, kala chana, kabuli chana, kabuli chickpea | 364 60 19.5 6 | 200 | - | grain | 0.42
    chickpea, garbanzo bean, garbanzo | 364 60 19.5 6 | 200 | - | bean | 0.42
    chickpea curry, sambar, vegetable sambar | 95 13 4.5 3 | 245 | - | plain | -
    refried bean, baked bean | 95 15 5.3 1.4 | 250 | - | plain | -
    hummus | 200 15 7.5 13 | 246 | 30 | plain | -
    soya chunk, soy chunk, nutrela, soya bean, soybean | 360 31 48 5 | 65 | - | grain | 0.35

    onion, red onion, yellow onion, white onion, sweet onion | 42 9.4 1.2 0.1 | 160 | 110 | plain | -
    fried onion, birista, crispy fried onion | 500 45 6 33 | 55 | - | plain | -
    pickled onion, pickled pink onion | 40 9 0.8 0.1 | 160 | - | plain | -
    spring onion, green onion, scallion, leek | 32 7.3 1.8 0.2 | 100 | 15 | plain | -
    shallot | 72 17 2.5 0.1 | 160 | 25 | plain | -
    garlic, garlic clove | 149 33 6.4 0.5 | 136 | 4 | seasoning | -
    ginger, ginger julienne | 80 18 1.8 0.8 | 96 | 6 | seasoning | -
    ginger garlic paste, garlic ginger paste, garlic paste, ginger paste | 110 24 4 1 | 240 | 15 | seasoning | -
    tomato, roma tomato, plum tomato, canned tomato, crushed tomato, diced tomato, san marzano tomato | 20 4.2 0.9 0.2 | 185 | 100 | plain | -
    cherry tomato | 20 4.2 0.9 0.2 | 150 | 15 | plain | -
    tomato puree, tomato passata | 38 9 1.7 0.2 | 250 | - | plain | -
    tomato paste | 82 19 4.3 0.5 | 262 | 16 | plain | -
    sun dried tomato | 230 45 12 4 | 54 | 3 | plain | -
    potato, russet potato, yellow potato, boiled potato | 77 17 2 0.1 | 150 | 150 | plain | -
    baby potato | 77 17 2 0.1 | 150 | 40 | plain | -
    sweet potato, yam | 90 21 1.5 0.1 | 135 | 150 | plain | -
    french fry, fry | 270 36 3.5 13 | 115 | - | plain | -
    carrot | 41 9.6 0.9 0.2 | 125 | 65 | plain | -
    pea, green pea, matar | 81 14 5.6 0.4 | 145 | - | plain | -
    bean, green bean, french bean, string bean, cluster bean | 31 7 1.9 0.2 | 110 | 5 | plain | -
    mixed vegetable, vegetable, veggie, mix vegetable | 55 10 2.7 0.3 | 145 | - | plain | -
    cauliflower, gobi, cauliflower floret | 25 5 1.9 0.3 | 107 | 500 | plain | -
    broccoli, broccoli floret | 34 6.6 2.8 0.4 | 90 | 350 | plain | -
    cabbage, purple cabbage, green cabbage, napa cabbage | 25 5.8 1.3 0.1 | 80 | 800 | plain | -
    capsicum, bell pepper, green pepper, red pepper, red bell pepper, green bell pepper, yellow bell pepper, sweet pepper, roasted red pepper | 27 6 1 0.3 | 140 | 120 | plain | -
    spinach, palak, spinach leaf, baby spinach, kale, methi, fenugreek leaf, methi leaf, amaranth leaf, green | 26 3.8 2.9 0.5 | 30 | 5 | plain | -
    lettuce, romaine lettuce, head romaine lettuce, arugula, rocket | 17 3.3 1.3 0.3 | 45 | 400 | plain | -
    mushroom, button mushroom, white mushroom, shiitake mushroom, wild mushroom | 25 4 3 0.3 | 75 | 15 | plain | -
    okra, bhindi, lady finger, ladyfinger okra | 33 7.5 1.9 0.2 | 100 | 12 | plain | -
    eggplant, brinjal, aubergine, baingan | 25 5.9 1 0.2 | 82 | 250 | plain | -
    zucchini, courgette, bottle gourd, lauki, ridge gourd, squash, bitter gourd, karela | 17 3.3 1.1 0.3 | 120 | 200 | plain | -
    pumpkin, butternut squash | 35 8.5 1 0.1 | 120 | - | plain | -
    cucumber, english cucumber, persian cucumber | 15 3.6 0.7 0.1 | 120 | 200 | plain | -
    celery, celery stalk, celery rib, asparagus | 16 3 0.9 0.2 | 100 | 40 | plain | -
    beetroot, beet, red beetroot, radish, turnip, mooli | 35 7.8 1.3 0.2 | 135 | 80 | plain | -
    corn, sweet corn, sweet corn kernel, corn kernel, baby corn, corn cob | 90 19 3.3 1.3 | 150 | 100 | plain | -
    drumstick, moringa | 37 8.5 2.1 0.2 | 100 | 40 | plain | -
    bean sprout, soybean sprout, sprout, moong sprout | 35 6 3.5 0.3 | 100 | - | plain | -
    olive, black olive, kalamata olive, green olive, caper | 145 5 1 14 | 135 | 4 | plain | -
    artichoke, artichoke heart | 55 8 2.5 1.5 | 168 | 20 | plain | -
    pickle, pickle chip, dill pickle, dill pickle chip, gherkin | 12 2.4 0.5 0.3 | 155 | 7 | plain | -
    avocado, haas avocado | 160 8.5 2 14.7 | 150 | 150 | plain | -
    tamarind, tamarind pulp, tamarind paste | 239 62 2.8 0.6 | 240 | 15 | seasoning | -

    lemon, lime | 29 9 1 0.2 | 212 | 55 | seasoning | -
    apple, pear | 54 14 0.3 0.2 | 110 | 180 | plain | -
    banana | 89 23 1.1 0.3 | 150 | 118 | plain | -
    mango | 60 15 0.8 0.4 | 165 | 200 | plain | -
    orange | 47 12 0.9 0.1 | 180 | 130 | plain | -
    orange juice, apple juice, juice, pineapple juice | 46 11 0.5 0.1 | 248 | - | plain | -
    pineapple, papaya, melon, watermelon, peach, plum, apricot, guava, kiwi | 48 12 0.7 0.2 | 160 | 100 | plain | -
    strawberry, blueberry, raspberry, berry, mixed berry, blackberry | 45 10.5 0.8 0.4 | 145 | 12 | plain | -
    cherry, maraschino cherry, grape, pomegranate, pomegranate aril | 72 17 1.1 0.5 | 160 | 5 | plain | -
    acai, acai puree, acai puree packet | 70 4 1 5 | 230 | 100 | plain | -
    raisin, golden raisin, kishmish, sultana, currant, dried cranberry, cranberry | 300 76 3 0.4 | 150 | 0.5 | plain | -
    date, fig, dried fig, dried apricot, prune | 277 73 2 0.3 | 150 | 8 | plain | -

    cashew, cashew nut, kaju, cashew paste | 570 29 18.5 45 | 135 | 1.5 | plain | -
    almond, badam | 579 21.5 21 50 | 140 | 1.2 | plain | -
    walnut, pecan | 665 14 14 67 | 105 | 4 | plain | -
    pistachio, pista | 560 27 20 45 | 125 | 0.7 | plain | -
    peanut, groundnut, moongphali | 567 16 26 49 | 146 | 0.7 | plain | -
    nut, mixed nut, hazelnut, pine nut, dry fruit | 600 21 19 52 | 135 | 1.5 | plain | -
    nut and raisin, mixed nut and raisin, trail mix | 460 45 12 28 | 140 | - | plain | -
    peanut butter, almond butter, creamy peanut butter | 590 21 24 50 | 256 | 16 | plain | -
    sesame, sesame seed, til, white sesame seed, tahini, tahini paste | 585 22 18 51 | 144 | 5 | plain | -
    chia, chia seed, flax seed, flaxseed, poppy seed, khus khus | 500 38 18 34 | 160 | 5 | plain | -
    pumpkin seed, sunflower seed, melon seed, magaz | 565 13 28 48 | 130 | 5 | plain | -
    coconut, fresh coconut, grated coconut, shredded coconut | 354 15 3.3 33.5 | 85 | 400 | plain | -
    desiccated coconut, dried coconut, dry coconut, coconut flake, toasted coconut flake | 660 24 7 64.5 | 85 | - | plain | -

    sugar, white sugar, granulated sugar, raw sugar, caster sugar | 390 100 0 0 | 200 | 4 | plain | -
    brown sugar, light brown sugar, dark brown sugar | 380 98 0.1 0 | 215 | 4 | plain | -
    powdered sugar, icing sugar, confectioners sugar, confectioner s sugar, confectioners s sugar | 389 100 0 0 | 120 | 4 | plain | -
    jaggery, gur | 383 97 0.4 0.1 | 200 | 10 | plain | -
    honey, honeycomb, honey drizzle, raw honeycomb | 304 82 0.3 0 | 340 | 10 | plain | -
    maple syrup, syrup, corn syrup, sugar syrup, molasses | 275 69 0 0.1 | 320 | 15 | plain | -
    jam, marmalade | 260 68 0.4 0.1 | 320 | 20 | plain | -
    chocolate, dark chocolate, milk chocolate, chocolate chip, milk chocolate chip, chocolate shaving, dark chocolate shaving, nutella | 540 57 6 33 | 170 | 10 | plain | -
    cocoa, cocoa powder, unsweetened cocoa powder | 228 58 19.6 13.7 | 86 | 5 | plain | -
    vanilla pudding, pudding mix, instant vanilla pudding, custard | 370 92 0.5 0.5 | 150 | 96 | plain | -
    yeast, dry yeast, gelatin, agar agar | 325 41 40 7 | 150 | 7 | seasoning | -
    """

    /// Name (as words) -> food.
    private static let foods: [String: Food] = {
        var out: [String: Food] = [:]
        for row in rows.split(separator: "\n") {
            let cols = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cols.count == 6 else { continue }
            let n = cols[1].split(separator: " ").compactMap { Double($0) }
            guard n.count == 4 else { continue }
            let kind: Food.Kind = switch cols[4] {
            case "meat": .meat
            case "grain": .grain
            case "seasoning": .seasoning
            case "fat": .fat
            case "bean": .bean
            default: .plain
            }
            let food = Food(kcal: n[0], carbs: n[1], protein: n[2], fat: n[3],
                            cup: Double(cols[2]), piece: Double(cols[3]), kind: kind, cooked: Double(cols[5]))
            for name in cols[0].split(separator: ",") {
                out[words(String(name)).joined(separator: " ")] = food
            }
        }
        return out
    }()
    private static let longestName = foods.keys.map { $0.split(separator: " ").count }.max() ?? 1
    /// Row count, so a test can tell a broken row from a missing food.
    static var isWellFormed: Bool {
        rows.split(separator: "\n").allSatisfy { row in
            let cols = row.split(separator: "|")
            return row.trimmingCharacters(in: .whitespaces).isEmpty
                || (cols.count == 6 && cols[1].split(separator: " ").compactMap { Double($0) }.count == 4)
        }
    }

    /// Lowercase singular words: "Red Chillies" -> ["red", "chili"], "purée" -> "puree".
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .split { !$0.isLetter && !$0.isNumber }
            .map { singular(String($0)) }
    }

    private static let irregular = [
        "leaves": "leaf", "loaves": "loaf", "halves": "half", "chilli": "chili", "chile": "chili", "chilies": "chili",
        "chillies": "chili", "chiles": "chili", "chilly": "chili", "tomatoes": "tomato", "potatoes": "potato",
        "mangoes": "mango", "radishes": "radish", "peaches": "peach", "yoghurt": "yogurt", "yoghurts": "yogurt",
        "cookies": "cookie", "hummus": "hummus", "asparagus": "asparagus", "couscous": "couscous", "molasses": "molasses",
        "khus": "khus", "swiss": "swiss", "chickpeas": "chickpea", "wheat": "wheat", "anchovies": "anchovy",
        "curry": "curry", "colour": "colour", "purees": "puree", "pureed": "puree", "sprigs": "sprig",
    ]

    private static func singular(_ w: String) -> String {
        if let known = irregular[w] { return known }
        guard w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") else { return w }
        if w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        return String(w.dropLast())
    }

    /// Per 100 g of `food` as this line has it: cooked rice is mostly water, a can of beans is cooked.
    static func per100(_ food: Food, line: String) -> (kcal: Double, carbs: Double, protein: Double, fat: Double) {
        let f = isCooked(food, line: line) ? food.cooked ?? 1 : 1
        return (food.kcal * f, food.carbs * f, food.protein * f, food.fat * f)
    }

    static func isCooked(_ food: Food, line: String) -> Bool {
        guard food.cooked != nil else { return false }
        let w = Set(words(line))
        if !w.isDisjoint(with: ["uncooked", "raw", "dry", "dried", "soaked", "overnight"]) { return false }
        if food.kind == .bean { return true }
        return !w.isDisjoint(with: ["cooked", "boiled", "steamed", "leftover", "canned", "can", "tin", "tinned", "rotisserie"])
    }

    /// The food a line names.
    static func match(_ line: String) -> Food? {
        let plain = line.replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
        // "onion, finely chopped", "powdered sugar for dusting": the food comes first.
        let lead = plain.replacingOccurrences(of: #"(,|;|\bfor\b|\bwith\b|\binto\b|\bin\b).*"#, with: "",
                                              options: [.regularExpression, .caseInsensitive])
        for part in [lead, plain, line] {
            if let food = find(in: words(part)) { return food }
        }
        return nil
    }

    private static func find(in words: [String]) -> Food? {
        guard !words.isEmpty else { return nil }
        for size in stride(from: min(longestName, words.count), through: 1, by: -1) {
            for start in stride(from: words.count - size, through: 0, by: -1) {
                if let food = foods[words[start..<(start + size)].joined(separator: " ")] { return food }
            }
        }
        return nil
    }
}
