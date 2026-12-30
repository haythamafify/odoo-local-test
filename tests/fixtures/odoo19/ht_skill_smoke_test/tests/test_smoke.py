from odoo.tests.common import TransactionCase


class TestHtSkillSmoke(TransactionCase):

    def test_01_registry_and_orm(self):
        self.assertTrue(self.env.registry)
        self.assertIn('ht.skill.smoke', self.env)

    def test_02_create_read_write_search(self):
        Model = self.env['ht.skill.smoke']
        rec = Model.create({'name': 'smoke1', 'counter': 1})
        self.assertTrue(rec.id)
        self.assertEqual(rec.name, 'smoke1')
        self.assertEqual(rec.counter, 1)
        rec.write({'name': 'smoke2', 'counter': 2})
        self.assertEqual(rec.name, 'smoke2')
        self.assertEqual(rec.counter, 2)
        found = Model.search([('name', '=', 'smoke2')])
        self.assertIn(rec, found)
        data = Model.browse(rec.id).read(['name', 'counter'])
        self.assertEqual(data[0]['name'], 'smoke2')
        self.assertEqual(data[0]['counter'], 2)

    def test_03_search_empty(self):
        Model = self.env['ht.skill.smoke']
        self.assertFalse(Model.search([('name', '=', 'does-not-exist-xyz')]))
