import asyncio
import os
import sys
import tempfile
import unittest
from unittest.mock import patch

_database_dir = tempfile.TemporaryDirectory()
os.environ["DB_PATH"] = os.path.join(_database_dir.name, "test.sqlite3")
os.environ.pop("COOKIES_BROWSER", None)
sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from app import main


class YtDlpTimeoutTests(unittest.TestCase):
    def test_download_subprocess_has_a_hard_timeout(self):
        with patch.object(main, "COOKIES_FILE", ""), patch.object(
            main.subprocess, "run", return_value=main.subprocess.CompletedProcess([], 0, "{}", "")
        ) as run:
            main._run_ytdlp(["--dump-json"], "https://example.com/video")
        self.assertEqual(run.call_args.kwargs["timeout"], main.YTDLP_TIMEOUT_S)

    def test_timeout_becomes_a_retryable_import_error(self):
        timed_out = main.subprocess.TimeoutExpired(["yt-dlp"], main.YTDLP_TIMEOUT_S)
        with patch.object(main, "COOKIES_FILE", ""), patch.object(
            main.subprocess, "run", side_effect=timed_out
        ):
            with self.assertRaisesRegex(RuntimeError, "download timed out"):
                main._run_ytdlp(["--dump-json"], "https://example.com/video")


class PersistentImportTests(unittest.TestCase):
    def setUp(self):
        with main._db_transaction() as conn:
            conn.execute("DELETE FROM imported_recipes")
            conn.execute("DELETE FROM import_jobs")
        main.RECIPES.clear()

    def test_queued_job_survives_and_is_marked_failed_after_restart(self):
        job = {
            "id": "job-restart-test", "status": "queued", "url": "https://example.com/reel",
            "target_language": "en", "user_id": None, "recipe_id": None,
            "error_message": None,
        }
        main._create_import_job(job)
        main._restore_import_state()
        restored = main._get_import_job(job["id"])
        self.assertEqual(restored["status"], "error")
        self.assertIn("backend restart", restored["error_message"])

    def test_completed_recipe_and_job_are_durable_together(self):
        job = {
            "id": "job-complete-test", "status": "queued", "url": "https://example.com/reel",
            "target_language": "en", "user_id": None, "recipe_id": None,
            "error_message": None,
        }
        recipe = {"id": "recipe-durable-test", "title": "Test", "ingredients": []}
        main._create_import_job(job)
        main._complete_import_job(job["id"], recipe)
        main.RECIPES.clear()
        main._restore_import_state()
        self.assertEqual(main._get_import_job(job["id"])["status"], "done")
        self.assertEqual(main.RECIPES[recipe["id"]]["title"], "Test")

    def test_import_result_is_private_and_removed_after_delivery(self):
        job = {
            "id": "job-private-test", "status": "queued", "url": "https://example.com/reel",
            "target_language": "en", "user_id": None, "recipe_id": None,
            "error_message": None,
        }
        recipe = {"id": "recipe-private-test", "title": "Private", "ingredients": []}
        main._create_import_job(job)
        main._complete_import_job(job["id"], recipe)
        self.assertTrue(main.RECIPES[recipe["id"]]["private_import"])
        listed = asyncio.run(main.list_recipes())
        self.assertNotIn(recipe["id"], {item["id"] for item in listed})
        delivered = asyncio.run(main.get_recipe(recipe["id"]))
        self.assertEqual(delivered["title"], "Private")
        self.assertNotIn(recipe["id"], main.RECIPES)
        self.assertIsNone(main._get_import_job(job["id"]))


class NutritionVolumeTests(unittest.TestCase):
    def test_common_ingredient_cups_use_distinct_masses(self):
        self.assertAlmostEqual(main._parse_grams("1 cup all-purpose flour"), 120)
        self.assertAlmostEqual(main._parse_grams("1 cup sugar"), 200)
        self.assertAlmostEqual(main._parse_grams("1 cup milk"), 240)

    def test_volume_units_use_density_and_unknown_food_is_not_guessed(self):
        self.assertAlmostEqual(main._parse_grams("250 ml water"), 250, places=1)
        self.assertAlmostEqual(main._parse_grams("1 tbsp oil"), 13.625, places=1)
        self.assertIsNone(main._parse_grams("1 cup mystery ingredient"))
        self.assertIsNone(main._parse_grams("30 ml mystery ingredient"))

    def test_unmeasurable_volume_is_omitted_from_nutrition(self):
        estimate = main.estimate_nutrition(
            [{"items": ["1 cup mystery ingredient"]}], servings=1
        )
        self.assertEqual(estimate["calories"], 0)
        self.assertEqual(estimate["breakdown"], [])


class DirectionQualityTests(unittest.TestCase):
    def test_empty_delimiters_are_removed_from_recipe_directions(self):
        output = main._validated_directions([
            "Combine eggs () cocoa powder [ ] and sugar.",
            "Add { } vanilla.",
        ])
        self.assertEqual(output, [
            "Combine eggs cocoa powder and sugar.",
            "Add vanilla.",
        ])

    def test_dangling_container_is_joined_to_following_action(self):
        output = main._validated_directions([
            "In a mixing bowl",
            "Combine eggs and cocoa powder until smooth.",
        ])
        self.assertEqual(output, [
            "In a mixing bowl, combine eggs and cocoa powder until smooth.",
        ])


class AuthKeyTests(unittest.TestCase):
    def test_no_key_configured_allows_everything(self):
        with patch.object(main, "API_KEY", ""):
            self.assertTrue(main._key_ok(""))
            self.assertTrue(main._key_ok("anything"))

    def test_configured_key_must_match(self):
        with patch.object(main, "API_KEY", "s3cret"):
            self.assertTrue(main._key_ok("s3cret"))
            self.assertFalse(main._key_ok(""))
            self.assertFalse(main._key_ok("wrong"))


class CaptionParagraphStepTests(unittest.TestCase):
    def test_step_paragraphs_are_not_swallowed_as_ingredients(self):
        # Shape of a real production caption (S'mores cookie bars, 2026-12-20):
        # ingredient lines, then full-sentence steps with no Ingredients:/Method:
        # break before them. "In a bowl add…" and "Put…" used to land in the
        # ingredient list and the first steps were lost.
        caption = (
            "S'mores cookie bars!\n\n"
            "Ingredients:\n\n"
            "1/2 cup melted unsalted butter (cooled)\n"
            "1/2 cup brown sugar\n"
            "1 egg (room temp)\n"
            "graham crackers\n\n"
            "In a bowl add cooled melted butter than add light brown sugar and "
            "granulated sugar. Mix it well. When batter is smooth add egg and "
            "vanilla extract, whisk for 2-3 mins.\n\n"
            "Put parchment paper in 9x9 baking dish and add graham crackers as "
            "a base. Add half of the cookie dough and spread evenly.\n"
            "Preheat oven to 350 F.\n"
            "In a preheated oven bake for 25 mins or until marshmallows are "
            "melted and cookie dough is lightly golden.\n"
            "Let it cool completely before cutting. :)"
        )
        parsed = main.assemble_recipe(caption, "", "", False, video_title="", author="")
        items = [i for g in parsed["ingredients"] for i in g["items"]]
        dirs = [d["text"] for d in parsed["directions"]]
        self.assertIn("1/2 cup brown sugar", items)
        self.assertFalse(any(i.startswith("In a bowl add") for i in items))
        self.assertFalse(any(i.startswith("Put parchment") for i in items))
        self.assertTrue(any("In a bowl add" in d for d in dirs))
        self.assertTrue(any("Put parchment" in d for d in dirs))
        self.assertTrue(all(not d.rstrip().endswith(":)") for d in dirs))


class ImportJobHappyPathTests(unittest.TestCase):
    """Regression: a complete caption (no OCR needed) must finish the job.

    `ocr_text` was only assigned inside the OCR branch but read unconditionally
    afterwards, so exactly the easiest reels crashed the job with
    UnboundLocalError. Everything external (yt-dlp, whisper, translate) is faked.
    """

    CAPTION = (
        "Test Bars\n\nIngredients:\n200g flour\n100g sugar\n2 eggs\n\n"
        "Directions:\nMix flour and sugar in a bowl.\n"
        "Add the eggs and whisk until smooth.\nBake for 20 minutes until golden."
    )

    def setUp(self):
        with main._db_transaction() as conn:
            conn.execute("DELETE FROM imported_recipes")
            conn.execute("DELETE FROM import_jobs")
        main.RECIPES.clear()

    def test_complete_caption_job_finishes_without_ocr(self):
        import json as _json
        import pathlib
        from types import SimpleNamespace

        meta = {"description": self.CAPTION, "uploader": "testchef",
                "title": "Test Bars", "thumbnail": None}

        def fake_ytdlp(args, url):
            if "--dump-json" in args:
                return main.subprocess.CompletedProcess(args, 0, _json.dumps(meta), "")
            template = args[args.index("-o") + 1]
            ext = "m4a" if "audio" in template else "mp4"
            path = pathlib.Path(template.replace("%(ext)s", ext))
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"fake-media")
            return main.subprocess.CompletedProcess(args, 0, "", "")

        job_id = "job-happy-path"
        main._create_import_job({
            "id": job_id, "status": "queued", "url": "https://example.com/reel",
            "target_language": "en", "user_id": None, "recipe_id": None,
            "error_message": None,
        })
        with patch.object(main, "_run_ytdlp", side_effect=fake_ytdlp), \
                patch.object(main, "detect_speech", return_value=(True, 12.0)), \
                patch.object(main, "transcribe", return_value=SimpleNamespace(
                    text="Mix flour and sugar. Add eggs and whisk.",
                    language="en", language_probability=0.99)), \
                patch.object(main, "_save_reel_cover", return_value=None), \
                patch("app.translate.translate_texts", side_effect=lambda texts, target: list(texts)), \
                patch("app.translate.detect_confident_language", return_value="en"):
            main._process_reel_import(job_id, "https://example.com/reel", "en", None)

        job = main._get_import_job(job_id)
        self.assertEqual(job["status"], "done", job)
        self.assertIsNone(job["error_message"])
        recipe = main.RECIPES[job["recipe_id"]]
        self.assertTrue(any(g["items"] for g in recipe["ingredients"]))
        self.assertGreaterEqual(len(recipe["directions"]), 2)


if __name__ == "__main__":
    unittest.main()
