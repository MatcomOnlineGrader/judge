import filecmp

from django.contrib.staticfiles.management.commands import collectstatic


class Command(collectstatic.Command):
    """Django's collectstatic, but it also replaces files whose content changed.

    Django skips a file when the collected copy is newer than the source. In a
    deploy the source can be older and still different: after a revert, Docker
    reuses the cached layer of the earlier version, with its old timestamps.
    """

    def delete_file(self, path, prefixed_path, source_storage):
        if self.storage.exists(prefixed_path) and not filecmp.cmp(
            source_storage.path(path), self.storage.path(prefixed_path), shallow=False
        ):
            if self.dry_run:
                self.log("Pretending to delete '%s'" % path)
            else:
                self.log("Deleting '%s'" % path)
                self.storage.delete(prefixed_path)
            return True
        return super().delete_file(path, prefixed_path, source_storage)
