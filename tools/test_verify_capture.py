"""Run /usr/bin/python3 -B -m unittest discover -s tools"""
import hashlib
import io
import json
import unittest
from zipfile import ZipFile

from verify_capture import report, verify


class MacVerificationTests(unittest.TestCase):
    def setUp(self):
        self.shot = dict(id="1", segment="a", photo="pic.jpg", thumbnail="thumb.jpg", orientation=6,
                         width=640, height=480, room="현관", important=False, manual=True)
        self.project = dict(name="<테스트>", schemaVersion=1, shots=[self.shot], notes=["<script>"],
                            roomPlans=[])
        self.files = {"pic.jpg": b"\xff\xd8\xff", "thumb.jpg": b"\xff\xd8\xff"}

    def archive(self, corrupt=False):
        buf = io.BytesIO()
        self.files["manifest.json"] = json.dumps(self.project).encode()
        hashes = {name: hashlib.sha256(data).hexdigest() for name, data in self.files.items()}
        with ZipFile(buf, "w") as z:
            if corrupt:
                self.files["pic.jpg"] += b"wrong"
            for name, data in self.files.items():
                z.writestr(name, data)
            z.writestr("checksums.json", json.dumps(hashes))
        return ZipFile(buf)

    def test_without_lidar_or_pose(self):
        with self.archive() as z:
            html = io.StringIO()
            report(z, verify(z), html)
            self.assertIn("위치 미확정", html.getvalue())
            self.assertNotIn("<script>", html.getvalue())
            self.assertIn("&lt;테스트&gt;", html.getvalue())

    def test_supplemental_wide_photo_has_no_pose(self):
        self.shot.update(zoom=0.5, tracking="supplemental")
        with self.archive() as z:
            html = io.StringIO()
            report(z, verify(z), html)
            self.assertIn("0.5× · 초광각 보조 사진", html.getvalue())
            self.assertNotIn("<svg", html.getvalue())
        self.shot.update(transform=[0] * 16)
        with self.archive() as z, self.assertRaisesRegex(ValueError, "Invalid supplemental"):
            verify(z)

    def test_bad_zoom(self):
        self.shot.update(zoom="2")
        with self.archive() as z, self.assertRaisesRegex(ValueError, "Invalid zoom"):
            verify(z)

    def test_segment_separation(self):
        self.shot.update(transform=[1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 2, 3, 1],
                         depth="d", confidence="c", depthWidth=2, depthHeight=2)
        self.project["shots"].append(dict(self.shot, id="2", segment="b", depth="d2", confidence="c2",
                                          photo="pic2.jpg", thumbnail="thumb2.jpg"))
        self.files.update({"d": bytes(16), "c": bytes(4), "d2": bytes(16), "c2": bytes(4),
                           "pic2.jpg": b"\xff\xd8\xff", "thumb2.jpg": b"\xff\xd8\xff"})
        with self.archive() as z:
            html = io.StringIO()
            report(z, verify(z), html)
            self.assertEqual(html.getvalue().count("<svg"), 2)
            self.assertNotIn("polyline", html.getvalue())

    def test_missing_photo(self):
        del self.files["pic.jpg"]
        with self.archive() as z, self.assertRaises(KeyError):
            verify(z)

    def test_bad_depth_size(self):
        self.shot.update(depth="d", depthWidth=2, depthHeight=2)
        self.files["d"] = bytes(15)
        with self.archive() as z, self.assertRaisesRegex(ValueError, "depth byte count"):
            verify(z)

    def test_bad_transform(self):
        self.shot.update(transform=[0] * 15)
        with self.archive() as z, self.assertRaisesRegex(ValueError, "Invalid transform"):
            verify(z)

    def test_unreferenced_assets(self):
        self.files["private-plan.pdf"] = b"unused blueprint"
        with self.archive() as z, self.assertRaisesRegex(ValueError, "unreferenced"):
            verify(z)

    def test_sha_mismatch(self):
        with self.archive(corrupt=True) as z, self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
            verify(z)
