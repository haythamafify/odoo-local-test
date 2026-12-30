from odoo import fields, models


class HtSkillSmoke(models.Model):
    _name = 'ht.skill.smoke'
    _description = 'HT Skill Smoke Test'

    name = fields.Char(required=True)
    counter = fields.Integer(default=0)
