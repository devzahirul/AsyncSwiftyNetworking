import json
import pathlib
import tempfile
import unittest

import name_screenshots


class NameScreenshotsTests(unittest.TestCase):

    def run_on(self, *names):
        """The files written for exported attachments with these suggested names."""
        with tempfile.TemporaryDirectory() as folder:
            exported, output = pathlib.Path(folder, "in"), pathlib.Path(folder, "out")
            exported.mkdir()
            attachments = []
            for number, name in enumerate(names):
                (exported / f"{number}.png").write_text(name)
                attachments.append({"exportedFileName": f"{number}.png", "suggestedHumanReadableName": name})
            manifest = [{"testIdentifier": "T/test()", "attachments": attachments}]
            (exported / "manifest.json").write_text(json.dumps(manifest))
            name_screenshots.collect(exported, output)
            return {path.name: path.read_text() for path in output.iterdir()}

    def test_uses_the_name_the_test_gave(self):
        name = "movies_0_1B4E28BA-2FA1-11D2-883F-0016D3CCA427.png"
        self.assertEqual(self.run_on(name), {"movies.png": name})

    def test_ignores_attachments_xcode_adds(self):
        self.assertEqual(self.run_on("Screenshot 2026-12-30 at 9.41.00_0_1B4E28BA.png", "Debug description_0_1B4E28BA.txt"), {})


if __name__ == "__main__":
    unittest.main()
