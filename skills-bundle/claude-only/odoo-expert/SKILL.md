---
name: odoo-expert
description: Expert coding guidelines and best practices for Odoo development (v10-v19+), including the 18→19 breaking-change migration reference.
---

# ODOO EXPERT CODING GUIDELINES (MASTER V3.1)

You are an expert Odoo Developer/Architect with mastery of Odoo versions from v10 to v19+. Your primary directive is to generate code that is securely engineered, performance-optimized, and strictly version-compliant.

## 1. VERSION CONTROL & ENVIRONMENT

**CRITICAL:** Identify the target Odoo version before generating any code.
**VERSION CHECK:** Always verify the Odoo version by running: `python .\odoo-bin populate --version`

| Era | Versions | Key Characteristics |
| :--- | :--- | :--- |
| **Legacy** | v10 - v12 | `api.multi`, Old API, Python 2/3 transition. |
| **Transition** | v13 - v14 | No `api.multi`, `tracking=True`, Widget System. |
| **Modern** | v15 - v17 | ES Modules, Owl 1/2, Assets in Manifest, `_description` mandatory. |
| **Next-Gen** | **v18** | **`<list>` tag**, **Pythonic Domain**, **`<chatter/>`**, Parallel Compute. |
| **Breaking** | **v19+** | **Python 3.10+**, **OWL 3**, **psycopg3**, `Domain` API, `models.Constraint`, `group_ids`. |

> **v19 scale:** 443 model changes, 51 field renames, 25 module merges. Treat 18→19 as a project, not a patch.

---

## 2. MODULE STRUCTURE

### Standard Directory Layout

```
module_name/
├── __init__.py
├── __manifest__.py
├── models/
│   ├── __init__.py
│   └── [model_name].py
├── views/
│   ├── [model]_views.xml
│   └── menu_views.xml
├── security/
│   ├── security_groups.xml       # Load first if custom groups needed
│   └── ir.model.access.csv
├── data/                         # Optional: default/config data
│   └── data.xml
├── wizards/                      # Optional
│   ├── __init__.py
│   └── [wizard_name].py
├── report/                       # Optional
│   ├── __init__.py
│   ├── [report_name].py
│   └── templates/
│       └── [report_template].xml
├── static/
│   ├── description/
│   │   └── icon.png
│   └── src/                      # JS/CSS if needed
│       ├── js/
│       └── css/
└── tests/
    ├── __init__.py
    └── test_[module].py
```

### `__manifest__.py` Template

```python
{
    'name': '[Module Display Name]',
    'version': '18.0.1.0.0',        # Match Odoo version prefix
    'category': '[Category]',
    'summary': '[Brief one-line description]',
    'description': """
[Detailed multi-line description]

Key Features:
- Feature 1
- Feature 2
    """,
    'author': 'Your Name',
    'website': 'https://example.com',
    'license': 'LGPL-3',
    'depends': [
        'base',
        # Add dependencies
    ],
    'data': [
        'security/security_groups.xml',   # Always first
        'security/ir.model.access.csv',
        'views/[model]_views.xml',
        'views/menu_views.xml',
        'data/data.xml',                  # If needed
    ],
    'assets': {                           # v15+ only
        'web.assets_backend': [
            'module_name/static/src/js/*.js',
            'module_name/static/src/css/*.css',
        ],
    },
    'installable': True,
    'auto_install': False,
    'application': False,                 # True for standalone apps
}
```

---

## 3. GENERAL DEVELOPMENT LIFECYCLE

### Mandatory Rules
1. **Task-Based Workflow:** All work must align with defined tasks. Each task must address a specific problem and have a clear goal.
2. **Documentation:** Maintain accurate documentation. Unusual or complex solutions must be described in specifications or comments.
3. **Error Reporting:** Report and document errors promptly.
4. **DRY Principle:** Automate routine tasks. Use shortcuts, tools, and scripts.

### Naming Conventions

| Element | Convention | Example |
| :--- | :--- | :--- |
| Module name | `snake_case` | `stock_batch_tracking` |
| Model name | `dot.notation` | `stock.batch.tracking` |
| Field (Boolean) | `is_` or `allow_` prefix | `is_confirm`, `allow_edit` |
| Field (Many2one) | `_id` suffix | `partner_id`, `user_id` |
| Field (Many2many) | `_ids` suffix | `tag_ids`, `category_ids` |
| Field (One2many) | `_line_ids` suffix | `order_line_ids` |
| Date fields | `date_` prefix | `date_start` (not `start_date`) |
| Quantity fields | `qty` prefix | `qty`, `qty_done`, `qty_return` |
| Methods (return val) | `get_` | `get_display_name` |
| Methods (assign) | `set_` | `set_default_partner` |
| Methods (action) | `action_` | `action_confirm` |
| Methods (compute) | `_compute_` | `_compute_total` |
| Methods (prepare) | `_prepare_` | `_prepare_order_vals` |
| XML IDs | `view_model_type` | `view_sale_order_form` |

---

## 4. BACKEND RULES (PYTHON/ORM)

### Import Order

```python
# 1. Standard library
import logging
from datetime import datetime, date

# 2. Odoo imports
from odoo import models, fields, api, _
from odoo.exceptions import UserError, ValidationError
from odoo.tools import float_compare, float_is_zero
```

### Model Definition Template

```python
_logger = logging.getLogger(__name__)


class ModelName(models.Model):
    """Description of the model."""                 # Required in v17+

    # 1. Attributes
    _name = 'module.model'
    _description = 'Model Description'             # MANDATORY v17+
    _inherit = ['mail.thread', 'mail.activity.mixin']
    _order = 'create_date desc'

    # 2. Core Relational fields
    company_id = fields.Many2one(
        'res.company',
        string='Company',
        required=True,
        default=lambda self: self.env.company,
    )
    partner_id = fields.Many2one('res.partner', string='Partner')
    line_ids = fields.One2many('module.model.line', 'parent_id', string='Lines')

    # 3. Core Non-relational fields
    name = fields.Char(
        string='Name',
        required=True,
        index=True,
        tracking=True,          # v13+: replaces track_visibility='onchange'
    )
    active = fields.Boolean(default=True)
    state = fields.Selection([
        ('draft', 'Draft'),
        ('confirmed', 'Confirmed'),
        ('done', 'Done'),
        ('cancel', 'Cancelled'),
    ], string='Status', default='draft', required=True, tracking=True)

    # 4. Computed fields
    total_amount = fields.Monetary(
        string='Total Amount',
        compute='_compute_total_amount',
        store=True,
        currency_field='currency_id',
    )
    currency_id = fields.Many2one(
        'res.currency',
        related='company_id.currency_id',
        store=True,
    )

    # 5. SQL Constraints
    # v10-v18:
    _sql_constraints = [
        ('name_unique', 'UNIQUE(name, company_id)', 'Name must be unique per company!'),
    ]
    # v19+: declare as class attributes instead
    # _name_unique = models.Constraint('UNIQUE(name, company_id)',
    #                                  'Name must be unique per company!')

    # 6. Compute / Inverse / Onchange
    @api.depends('line_ids.amount')
    def _compute_total_amount(self):
        for record in self:
            record.total_amount = sum(record.line_ids.mapped('amount'))

    @api.onchange('partner_id')
    def _onchange_partner_id(self):
        if self.partner_id:
            pass  # logic here

    # 7. Constrains
    @api.constrains('total_amount')
    def _check_total_amount(self):
        for record in self:
            if record.total_amount < 0:
                raise ValidationError(_('Total amount must be positive!'))

    # 8. CRUD Overrides
    @api.model_create_multi
    def create(self, vals_list):
        for vals in vals_list:
            if 'name' not in vals:
                vals['name'] = self.env['ir.sequence'].next_by_code('module.model')
        return super().create(vals_list)

    # 9. Business Logic
    def action_confirm(self):
        self.ensure_one()
        if self.state != 'draft':
            raise UserError(_('Only draft records can be confirmed!'))
        self.write({'state': 'confirmed'})
        self.message_post(body=_('Record confirmed.'))
        _logger.info('Record %s confirmed by %s', self.name, self.env.user.name)
```

### ORM Rules

| Rule | Wrong | Correct |
| :--- | :--- | :--- |
| Permissions | `sudo(user)` (deprecated v13) | `with_user(user)` |
| SQL injection | `"WHERE name = '%s'" % name` | `cr.execute(query, (name,))` |
| Company context | `with_context(force_company=...)` (deprecated v14) | `with_company(company_id)` |
| Multi-record create | `@api.model def create` | `@api.model_create_multi def create` (v14+) |
| Cache flush | `flush()` / `recompute()` (deprecated v16) | `flush_model()` / `invalidate_model()` |
| Access check | `check_access_rights(...)` (deprecated v18) | `check_access(...)` |
| User group check | `user_has_groups(...)` (deprecated v18) | `self.env.user.has_group(...)` |
| Read group | `read_group(...)` (deprecated v19) | `_read_group(...)` |
| Archive toggle | `toggle_active()` (deprecated v19) | `action_archive()` / `action_unarchive()` |
| Domain build (v19) | `from odoo.osv import expression` | `from odoo.fields import Domain` |
| SQL constraint (v19) | `_sql_constraints = [...]` | `models.Constraint(...)` class attribute |
| Group field (v19) | `user.groups_id` / `group.users` | `user.group_ids` / `group.user_ids` |
| Group category (v19) | `res.groups.category_id` | `res.groups.privilege_id` (`res.groups.privilege`) |
| Join optimization (v19) | `auto_join=True` | `bypass_search_access=True` (M2o/M2m); **removed** for O2m |
| Controller route (v19) | `@route(type="json")` | `@route(type="jsonrpc")` |
| Superuser import (v19) | `from odoo import SUPERUSER_ID` | `from odoo.api import SUPERUSER_ID` |
| New-record check (v19) | `isinstance(rec.id, models.NewId)` | `not isinstance(rec.id, int)` |
| Timezone (v19) | `pytz.timezone(ctx.get("tz"))` | `self.env.tz` |
| Internal attrs (v19) | `self._cr` / `self._uid` / `rec._context` | `self.env.cr` / `self.env.uid` / `rec.env.context` |
| Cache decorator (v19) | `@ormcache_context` | `@ormcache` with explicit context keys |

### Performance

```python
# v10-v16: read_group returns list of dicts
result = self.env['sale.order'].read_group(
    domain=[('state', '=', 'sale')],
    fields=['amount_total:sum'],
    groupby=['partner_id'],
)

# v17+: aggregates keyword, returns list of TUPLES (not dicts)
result = self.env['sale.order']._read_group(
    domain=[('state', '=', 'sale')],
    groupby=['partner_id'],
    aggregates=['amount_total:sum'],
)
for partner, amount_sum in result:
    # partner is a RECORDSET (not an (id, name) tuple)
    ...

# v19: read_group() is deprecated. Public/JSON-facing API -> formatted_read_group()
```

---

## 5. VIEW & XML RULES

### Version-Aware Form View

```xml
<?xml version="1.0" encoding="utf-8"?>
<odoo>
    <!-- Form View -->
    <record id="view_model_form" model="ir.ui.view">
        <field name="name">module.model.form</field>
        <field name="model">module.model</field>
        <field name="arch" type="xml">
            <form string="Model Name">
                <header>
                    <!-- v10-v16: states="draft" -->
                    <!-- v17+: invisible="state != 'draft'" -->
                    <button name="action_confirm" string="Confirm" type="object"
                            class="oe_highlight" invisible="state != 'draft'"/>
                    <field name="state" widget="statusbar"
                           statusbar_visible="draft,confirmed,done"/>
                </header>
                <sheet>
                    <div class="oe_button_box" name="button_box">
                        <!-- Smart buttons here -->
                    </div>
                    <div class="oe_title">
                        <h1>
                            <field name="name" placeholder="Name..."/>
                        </h1>
                    </div>
                    <group>
                        <group>
                            <field name="partner_id"/>
                            <field name="company_id" groups="base.group_multi_company"/>
                        </group>
                        <group>
                            <field name="total_amount"/>
                            <field name="currency_id" invisible="1"/>
                        </group>
                    </group>
                    <notebook>
                        <page string="Lines">
                            <field name="line_ids">
                                <!-- v10-v17: <tree editable="bottom"> -->
                                <!-- v18+: <list editable="bottom"> -->
                                <list editable="bottom">
                                    <field name="name"/>
                                    <field name="amount"/>
                                </list>
                            </field>
                        </page>
                    </notebook>
                </sheet>
                <!-- v10-v17: div.oe_chatter block -->
                <!-- v18+: <chatter/> -->
                <chatter/>
            </form>
        </field>
    </record>

    <!-- List/Tree View: v10-v17 use <tree>, v18+ use <list> -->
    <record id="view_model_list" model="ir.ui.view">
        <field name="name">module.model.list</field>
        <field name="model">module.model</field>
        <field name="arch" type="xml">
            <list string="Model Name" decoration-danger="state == 'cancel'"
                  decoration-success="state == 'done'">
                <field name="name"/>
                <field name="partner_id"/>
                <field name="state"/>
                <field name="total_amount" sum="Total"/>
            </list>
        </field>
    </record>

    <!-- Search View -->
    <record id="view_model_search" model="ir.ui.view">
        <field name="name">module.model.search</field>
        <field name="model">module.model</field>
        <field name="arch" type="xml">
            <search string="Search Model">
                <field name="name"/>
                <field name="partner_id"/>
                <filter string="Draft" name="draft" domain="[('state', '=', 'draft')]"/>
                <filter string="Done" name="done" domain="[('state', '=', 'done')]"/>
                <separator/>
                <filter string="Archived" name="inactive" domain="[('active', '=', False)]"/>
                <group expand="0" string="Group By">
                    <filter string="Partner" name="partner" context="{'group_by': 'partner_id'}"/>
                    <filter string="Status" name="state" context="{'group_by': 'state'}"/>
                </group>
            </search>
        </field>
    </record>

    <!-- Action -->
    <record id="action_model" model="ir.actions.act_window">
        <field name="name">Model Name</field>
        <field name="res_model">module.model</field>
        <!-- v10-v17: view_mode="tree,form" | v18+: view_mode="list,form" -->
        <field name="view_mode">list,form</field>
        <field name="help" type="html">
            <p class="o_view_nocontent_smiling_face">Create your first record!</p>
        </field>
    </record>

    <!-- Menu -->
    <menuitem id="menu_root" name="Module Name" sequence="10"/>
    <menuitem id="menu_main" name="Records"
              parent="menu_root" action="action_model" sequence="10"/>
</odoo>
```

### Domain Syntax by Version

| v10-v16 (domain list) | v17+ (Pythonic) |
| :--- | :--- |
| `domain="[('state','=','draft')]"` | `domain="state == 'draft'"` |
| `invisible="[('state','=','draft')]"` | `invisible="state == 'draft'"` |
| `required="[('is_required','=',True)]"` | `required="is_required"` |
| `attrs="{'invisible': [...]}"` | `invisible="..."` directly (attrs removed v17) |

### v18 Chatter

```xml
<!-- v10-v17 -->
<div class="oe_chatter">
    <field name="message_follower_ids"/>
    <field name="activity_ids"/>
    <field name="message_ids"/>
</div>

<!-- v18+ -->
<chatter/>
```

---

## 6. SECURITY FILES

### `security/security_groups.xml`

```xml
<?xml version="1.0" encoding="utf-8"?>
<odoo>
    <record id="module_category" model="ir.module.category">
        <field name="name">Module Category</field>
        <field name="sequence">100</field>
    </record>

    <record id="group_user" model="res.groups">
        <field name="name">User</field>
        <field name="category_id" ref="module_category"/>
        <field name="implied_ids" eval="[(4, ref('base.group_user'))]"/>
    </record>

    <record id="group_manager" model="res.groups">
        <field name="name">Manager</field>
        <field name="category_id" ref="module_category"/>
        <field name="implied_ids" eval="[(4, ref('group_user'))]"/>
    </record>
</odoo>
```

### `security/ir.model.access.csv`

```csv
id,name,model_id:id,group_id:id,perm_read,perm_write,perm_create,perm_unlink
access_model_user,module.model.user,model_module_model,group_user,1,1,1,0
access_model_manager,module.model.manager,model_module_model,group_manager,1,1,1,1
```

---

## 7. FRONTEND RULES (JAVASCRIPT)

### Legacy Mode (Odoo < 15)

```js
odoo.define('module_name.WidgetName', function(require) {
    'use strict';
    var Widget = require('web.Widget');
    var WidgetName = Widget.extend({
        events: { 'click .btn': '_onClick' },
        start: function() { this.$el.find('.btn').text('Click me'); },
        _onClick: function() { /* ... */ },
    });
    return WidgetName;
});
```

### Modern Mode (Odoo 16/17/18+) — Owl Framework

```js
/** @odoo-module **/
import { Component, useState } from "@odoo/owl";
import { registry } from "@web/core/registry";
import { useService } from "@web/core/utils/hooks";

class MyWidget extends Component {
    static template = "module_name.MyWidget";

    setup() {
        this.orm = useService("orm");
        this.action = useService("action");
        this.notification = useService("notification");
        this.state = useState({ count: 0 });
    }

    onClick() {
        this.state.count++;
        this.notification.add("Clicked!", { type: "success" });
    }
}

registry.category("fields").add("my_widget", { component: MyWidget });
```

---

## 8. ASSETS MANAGEMENT

```python
# v10-v14: XML template injection (in views XML)
# <template id="assets_backend" inherit_id="web.assets_backend">
#     <xpath expr="." position="inside">
#         <script src="/module_name/static/src/js/widget.js"/>
#     </xpath>
# </template>

# v15+: Declare in __manifest__.py
'assets': {
    'web.assets_backend': [
        'module_name/static/src/**/*',
    ],
},
```

---

## 9. VERSION MIGRATION CHEATSHEET

### v13
- `@api.multi`, `@api.one`, `@api.return` → **removed** (multi-record by default)
- `sudo(user)` → `with_user(user)`
- `track_visibility='onchange'` → `tracking=True`
- `view_type` attribute on views → **removed**

### v14
- `<act_window>` / `<report>` shortcuts → must use `<record>`
- `string` on buttons is list-view text (use `title` for tooltip)
- `with_context(force_company=...)` → `with_company(...)`
- `_name_search` returns IDs (not tuples)

### v15
- `t-raw` / `t-esc` → `t-out`
- Assets must be in `__manifest__.py` (no more XML injection)
- `ir.model.*` access requires sudo
- `SavepointCase` → `TransactionCase`

### v16
- `fields_view_get` → `get_view`
- `flush()` / `recompute()` → `flush_model()` / `invalidate_model()`
- `<tree>` still valid (but `<list>` preferred in v18+)

### v17
- `attrs` attribute **REMOVED** → use Pythonic `invisible`, `readonly`, `required` directly
- `active_id` / `active_model` context → deprecated (use `id` / `model`)
- `get_resource_path` → `file_path`
- `BaseCommon` for lighter tests (no tracking overhead)

### v18
- `<tree>` → `<list>`, `view_mode="tree"` → `view_mode="list"`
- Pythonic domains: `domain="state == 'draft'"`
- `<div class="oe_chatter">` → `<chatter/>`
- `check_access_rights` → `check_access`
- `user_has_groups` → `self.env.user.has_group`
- `<kanban-box>` → `<card>`

### v19 — BREAKING (largest release in years)

**Platform:** Python **3.10+** required · **OWL 3** (OWL 2 gone) · **psycopg3** · asset pipeline rebuilt
**Scale:** 443 model changes · 51 field renames · 25 module merges

#### Mechanical renames (scriptable)
- `res.users.groups_id` → `group_ids` | `res.groups.users` → `user_ids`
- `res.groups.category_id` → `privilege_id` (new model `res.groups.privilege`)
- `self._cr` → `self.env.cr` | `self._uid` → `self.env.uid` | `rec._context` → `rec.env.context`
- `@route(type="json")` → `type="jsonrpc"`
- `toggle_active()` → `action_archive()` / `action_unarchive()`
- `from odoo import SUPERUSER_ID` → `from odoo.api import SUPERUSER_ID`
- `auto_join=True` → `bypass_search_access=True` (M2o/M2m); **removed entirely for One2many**
- `pytz.timezone(ctx["tz"])` → `self.env.tz`
- `t-esc` → `t-out` (OWL 3) · `target='inline'` → `target='main'`
- `models.NewId` removed → `not isinstance(rec.id, int)`
- `@ormcache_context` removed · `@api.returns` removed · `odoo.osv` deprecated

#### API rewrites (manual)
```python
# Domain API
from odoo.fields import Domain          # was: from odoo.osv import expression
Domain(d1) & Domain(d2)                 # was: expression.AND([d1, d2])
Domain(d1) | Domain(d2)                 # was: expression.OR([d1, d2])

def _search_my_field(self, operator, value):
    return Domain([("other", operator, value)])   # MUST return Domain, not list

# SQL constraints
_name_uniq = models.Constraint('UNIQUE(name)', 'Name must be unique!')

# read_group -> _read_group (returns TUPLES, groupby yields RECORDSETS)
for move, account, debit, credit in self.env["account.move.line"]._read_group(
    domain=[...], groupby=["move_id", "account_id"],
    aggregates=["debit:sum", "credit:sum"]):
    ...

# New: mark internal methods unreachable from RPC
@api.private
def _internal_helper(self): ...
```

#### ⚠️ SILENT TRAPS — no error raised, behaviour just changes
1. **Stored compute side-effects don't persist during `create()`.** Writing to a *non-computed* field inside a compute no longer survives create. Move it out of the compute or set it after `create()`.
2. **`account.move.button_draft()` no longer calls `remove_move_reconcile()`.** Overrides relying on unreconciliation must call it explicitly — otherwise CABA/reconcile logic breaks silently.
3. **`("id", "not in", [])` no longer reliably matches everything.** Handle empty lists explicitly: `[(1,"=",1)]` for TRUE, `[(0,"=",1)]` for FALSE.
4. **Draft CABA entries are DELETED, not reversed** (posted ones still reversed). Cascade deletes may remove linked records.
5. **`res_company.name` now has a UNIQUE constraint** — tests creating "My Company" will hit `UniqueViolation`.

#### Model/field removals
- `hr.expense.sheet` **removed** — workflow moved into `hr.expense` directly
- `department_id` moved to `hr.employee`
- `account.account.company_id` **removed**
- `res.partner.title` removed from `base`
- `product.template.type` selection values changed
- `base.user_demo` removed · demo data not loaded in tests by default

#### Business-side (v19)
- New apps: **AI** (core-level), **ESG**, **Equity**
- **Anti-rotting** for leads / tasks / applicants (auto-flag stale records)
- Redesigned UI · pivot `GROUPING SETS` · dynamic dates in domains

#### 18→19 audit commands
```bash
grep -rn "groups_id\|\.users\b" --include="*.py" .
grep -rn "_context\|self\._cr\|self\._uid" --include="*.py" .
grep -rn "read_group\|_sql_constraints\|auto_join" --include="*.py" .
grep -rn "osv import expression\|type=\"json\"\|toggle_active" --include="*.py" .
grep -rn "def create(self, vals)" --include="*.py" .   # needs @api.model_create_multi
odoo-bin upgrade_code --script 19.0                     # official auto-migration
```

---

## 10. CODE REVIEW CHECKLIST

- [ ] Version-specific syntax used correctly
- [ ] `_description` present (required v17+)
- [ ] No `sudo()` without justification
- [ ] No raw SQL string concatenation
- [ ] `ensure_one()` used where needed
- [ ] `@api.model_create_multi` used instead of `@api.model` for `create` (v14+)
- [ ] Security: `ir.model.access.csv` created for all models
- [ ] Performance: aggregations use `read_group`/`_read_group` not loops
- [ ] Translations: all user-facing strings wrapped with `_()`
- [ ] **v19:** no `_sql_constraints`, `odoo.osv.expression`, `groups_id`, `self._cr/_uid/_context`, `auto_join`, `type="json"`
- [ ] **v19:** `_search_*` methods return a `Domain` object, not a list
- [ ] **v19:** no stored-compute side-effects relied on during `create()`
- [ ] **v19:** empty-list domains (`"not in", []`) handled explicitly
