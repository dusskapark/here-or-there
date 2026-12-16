"""The worker loads only modules from the signed application bundle."""
import sys
import os
import importlib.machinery as machinery
import importlib.util
from native_modules import NAMES

if len(sys.path) != 1 or not sys.flags.isolated or not sys.flags.no_site:
    raise RuntimeError("Unexpected module path")
frameworks = os.path.join(os.path.dirname(os.path.dirname(sys.path[0])), "Frameworks")


class BundledExtensions:
    @staticmethod
    def find_spec(fullname, path=None, target=None):
        filename = NAMES.get(fullname)
        if not filename:
            return None
        location = os.path.join(frameworks, filename)
        loader = machinery.ExtensionFileLoader(fullname, location)
        return importlib.util.spec_from_file_location(fullname, location, loader=loader)


sys.meta_path.insert(0, BundledExtensions)
import runpy
runpy.run_module("reconstruct", run_name="__main__")
