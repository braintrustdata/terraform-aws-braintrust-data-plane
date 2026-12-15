# Migrating to v9

Upgrade this module **one major version at a time**. Apply [v8.0.0](https://github.com/braintrustdata/terraform-aws-braintrust-data-plane/releases/tag/v8.0.0) before v9. v8.0.0 still creates the database at `module.database`.

v9 makes that module optional. A module-created database moves from `module.database` to `module.database[0]`. A `moved` block keeps that apply in place. Leave `create_database` unset, or set it to `true`, and the instance is not replaced.

## Existing database

`create_database = false` with `existing_postgres_connection` uses a database this module does not create. The module does not import that instance and does not change it. The caller opens the database port for the security groups listed under [Existing Postgres database](README.md#existing-postgres-database). The credentials secret must be in the deployment account and region, and the Terraform identity must be able to read it during plan.

The CloudWatch companion module's RDS alarms still expect a module-owned instance. Leave those alarms off in this mode.

## Rollback

v8 has no reverse `moved` block for the database address. After a v9 apply, a v8 plan destroys `module.database[0]` and creates `module.database`, which recreates the RDS instance. Do not downgrade to v8 after this apply.
