from odoo.tests.common import TransactionCase


class TestHtSkillFail(TransactionCase):

    def test_01_passes(self):
        self.assertTrue(True)

    def test_02_intentional_failure(self):
        self.assertTrue(False, 'intentional failure for odoo-local-test parser')
