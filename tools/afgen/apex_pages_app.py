"""Workspace pages: global page, home dashboard, workspace selector, onboarding, profile."""
from apxw import ML, c, g
import apexgen as A


def global_page():
    p = c("page", 0, name="Global Page")
    A.write_page(p)


def home():
    p = A.app_page(1, "Home", "HOME", "Home", "AUTHENTICATED")
    A.write_page(p)


def build():
    global_page()
    home()
