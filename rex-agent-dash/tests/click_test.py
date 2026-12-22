"""测补点击的范围：python3 tests/click_test.py。只算位置，不发送点击。"""
import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("click", os.path.join(HERE, "..", "click.py"))
click = importlib.util.module_from_spec(spec)
spec.loader.exec_module(click)

WINDOW = click.Rect(0, 33, 1470, 924)
SIZE = (29, 42, 18, 39)      # 29 列 42 行，单元格 18×39 像素，倍率 2


def hit(x, y, window=WINDOW, size=SIZE, scale=2.0):
    return click.within(click.Point(window.x + x, window.y + y), window, size, scale)


class Within(unittest.TestCase):
    def test_text(self):
        for x, y in ((1220, 94), (1300, 134), (1300, 900), (1462, 500)):
            self.assertTrue(hit(x, y), (x, y))

    def test_buttons_and_neighbours(self):
        for x, y in ((1450, 64), (1300, 22), (1000, 500), (1178, 500), (1480, 500), (1300, 930)):
            self.assertFalse(hit(x, y), (x, y))

    def test_other_display(self):
        moved = click.Rect(-1920, -200, 1400, 900)
        self.assertTrue(hit(1300, 400, moved, (30, 40, 9, 19), 1.0))
        self.assertFalse(hit(900, 400, moved, (30, 40, 9, 19), 1.0))
        self.assertFalse(hit(1390, 60, moved, (30, 40, 9, 19), 1.0))


if __name__ == "__main__":
    unittest.main()
