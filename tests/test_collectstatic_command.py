import os
import tempfile
from pathlib import Path

from django.core.management import call_command
from django.test import SimpleTestCase, override_settings


class CollectStaticTestCase(SimpleTestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.source = Path(tmp.name, "source", "app.js")
        self.target = Path(tmp.name, "root", "app.js")
        self.source.parent.mkdir()
        settings = override_settings(
            STATICFILES_DIRS=[str(self.source.parent)],
            STATICFILES_FINDERS=["django.contrib.staticfiles.finders.FileSystemFinder"],
            STATIC_ROOT=str(self.target.parent),
        )
        settings.enable()
        self.addCleanup(settings.disable)

    def collect(self, content, mtime, **options):
        self.source.write_text(content)
        os.utime(self.source, (mtime, mtime))
        call_command("collectstatic", interactive=False, verbosity=0, **options)

    def test_replaces_changed_file_with_older_timestamp(self):
        self.collect("new", 2000)
        self.collect("old", 1000)
        self.assertEqual(self.target.read_text(), "old")

    def test_keeps_unchanged_file(self):
        self.collect("same", 1000)
        os.utime(self.target, (3000, 3000))
        self.collect("same", 2000)
        self.assertEqual(self.target.stat().st_mtime, 3000)

    def test_dry_run_changes_nothing(self):
        self.collect("new", 2000)
        self.collect("old", 1000, dry_run=True)
        self.assertEqual(self.target.read_text(), "new")
