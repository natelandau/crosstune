"""turn each trial grant into a comp, and clear the trial fields on the entitlements row

Revision ID: 0071
Revises: 0070
"""

from __future__ import annotations

from alembic import op

revision = "0071"
down_revision = "0070"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("set local lock_timeout = '10s'")
    # A user holds at most one Premium comp, so a trial beside one merges into it. A comp
    # with no end never compares as earlier, so it keeps none.
    op.execute(
        """
        update grants comp
        set expires_at = trial.expires_at, updated_at = now()
        from grants trial
        where comp.kind = 'premium' and comp.source = 'comp'
          and trial.user_id = comp.user_id
          and trial.kind = 'premium' and trial.source = 'trial'
          and comp.expires_at < trial.expires_at
        """
    )
    op.execute(
        """
        delete from grants trial
        using grants comp
        where trial.kind = 'premium' and trial.source = 'trial'
          and comp.user_id = trial.user_id
          and comp.kind = 'premium' and comp.source = 'comp'
        """
    )
    op.execute(
        """
        update grants
        set source = 'comp', granted_by = 'system',
            reason = 'trial replaced by a comp with the same end', updated_at = now()
        where kind = 'premium' and source = 'trial'
        """
    )
    # The quota is the one the server resolves from the grants: Premium, plus the storage
    # add-on while both run. A fresh server_seq makes clients pull the row; updated_at stays
    # the row's.
    op.execute(
        """
        update entitlements e
        set premium_quota_bytes = case
                when exists (
                    select from grants g
                    where g.user_id = e.user_id and g.kind = 'premium'
                      and (g.expires_at is null or g.expires_at > now())
                ) and exists (
                    select from grants g
                    where g.user_id = e.user_id and g.kind = 'storage_addon'
                      and (g.expires_at is null or g.expires_at > now())
                ) then 53000000000
                else 3000000000
            end,
            trial_starts_at = null, trial_ends_at = null, server_seq = nextval('sync_seq')
        where premium_source = 'trial' or trial_starts_at is not null
           or trial_ends_at is not null or premium_quota_bytes = 100000000
        """
    )
    # A row that names a comp or a paid source names the grant that ends last, so its source
    # and end hold.
    op.execute(
        """
        update entitlements e
        set premium_source = 'comp', premium_expires_at = comp.expires_at
        from grants comp
        where comp.user_id = e.user_id and comp.kind = 'premium' and comp.source = 'comp'
          and e.premium_source = 'trial'
        """
    )


def downgrade() -> None:
    """Leave the comps: which of them were trials, and the trial each one merged, is not kept."""
