-- Migration: ticket_preview_seed
-- Session: T2 (ticket-preview). Authority: A-21 (living-doc §21.7 + class deltas),
--   ADR-037 (ticket_preview is credential-bearing ⇒ authorship='zuka' via the T1 split
--   rule; one active template per tier_class via the T1 unique index).
-- The QR is the non-functional deep-link magnet (painter 'deeplink'); the real credential
-- is Smart-Bucket-only (ADR-036). No coral. Money is UGX integer; table price is per-table.
-- Forward-only. No rollback migration.

INSERT INTO public.resource_template (resource_type, name, version, authorship, plan_min, tier_class, spec)
VALUES
('ticket_preview','stub_ordinary',1,'zuka','free','ordinary', $json${
  "layout":"ticket.stub","palette":"ink","tier_class":"ordinary",
  "structure":{"stub":"right","tear":"dashed","notches":true},
  "slots":[
    {"id":"tier_name","kind":"text","editable":false,"source":"tier.name","font":"data"},
    {"id":"admit","kind":"text","editable":false,"source":"tier.seats_per_unit","format":"ADMIT {n}"},
    {"id":"title","kind":"text","editable":false,"source":"gathering.title","truncate":"1line-ellipsis"},
    {"id":"meta","kind":"text","editable":false,"source":"gathering.starts_at + gathering.venue_name","font":"data","truncate":"1line-ellipsis"},
    {"id":"price","kind":"text","editable":false,"source":"tier.price_ugx","format":"UGX n,nnn","font":"data","tabular":true},
    {"id":"serial","kind":"text","editable":false,"locked":true,"painter":"preview_serial","font":"data"},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink","label":"Open in ZUKA"}
  ],
  "colorSet":["ink0","ink1","ink2","ink3","ink4","ink5"],
  "depth":{"shadow":"ambient-1","sheen":"linear","texture":"hairline"},
  "locked":["typography","spacing","qr","brandmark","all_slots"],
  "brandLaw":{"noCoral":true,"qrGrantsNothing":true,"static":true,"moneyNeverAnimates":true}
}$json$::jsonb),

('ticket_preview','stub_vip',1,'zuka','free','vip', $json${
  "layout":"ticket.stub","palette":"ink","tier_class":"vip",
  "structure":{"stub":"right","tear":"dashed","notches":false,"frame":"double_hairline_gold","corners":"die_cut","ghost":"VIP","foil":"emberGold","ground":"ink0_gradient"},
  "slots":[
    {"id":"tier_name","kind":"text","editable":false,"source":"tier.name","font":"data","foil":true},
    {"id":"admit","kind":"text","editable":false,"source":"tier.seats_per_unit","format":"ADMIT {n}"},
    {"id":"title","kind":"text","editable":false,"source":"gathering.title","truncate":"1line-ellipsis"},
    {"id":"meta","kind":"text","editable":false,"source":"gathering.starts_at + gathering.venue_name","font":"data","truncate":"1line-ellipsis"},
    {"id":"price","kind":"text","editable":false,"source":"tier.price_ugx","format":"UGX n,nnn","font":"data","tabular":true,"tint":"emberGold"},
    {"id":"serial","kind":"text","editable":false,"locked":true,"painter":"preview_serial","font":"data"},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink","label":"Open in ZUKA"}
  ],
  "colorSet":["ink0","ink1","emberGold","ink5"],
  "depth":{"shadow":"ambient-1","sheen":"linear","texture":"hairline","aura":"gold"},
  "locked":["typography","spacing","qr","brandmark","all_slots"],
  "brandLaw":{"noCoral":true,"qrGrantsNothing":true,"static":true,"moneyNeverAnimates":true}
}$json$::jsonb),

('ticket_preview','stub_table',1,'zuka','free','table', $json${
  "layout":"ticket.stub","palette":"kampala_forest","tier_class":"table",
  "structure":{"stub":"right","tear":"dashed","notches":true,"seatTicks":"tier.seats_per_unit","ghost":"×{n}"},
  "slots":[
    {"id":"tier_name","kind":"text","editable":false,"source":"tier.name","font":"data"},
    {"id":"admit","kind":"text","editable":false,"source":"tier.seats_per_unit","format":"ADMITS {n}","chip":"gold"},
    {"id":"title","kind":"text","editable":false,"source":"gathering.title","truncate":"1line-ellipsis"},
    {"id":"meta","kind":"text","editable":false,"source":"gathering.starts_at + gathering.venue_name","font":"data","truncate":"1line-ellipsis"},
    {"id":"price","kind":"text","editable":false,"source":"tier.price_ugx","format":"UGX n,nnn","font":"data","tabular":true,"note":"per table"},
    {"id":"serial","kind":"text","editable":false,"locked":true,"painter":"preview_serial","font":"data"},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink","label":"Open in ZUKA"}
  ],
  "colorSet":["kampalaForest","ink5","emberGold"],
  "depth":{"shadow":"ambient-1","sheen":"linear","texture":"hairline"},
  "locked":["typography","spacing","qr","brandmark","all_slots"],
  "brandLaw":{"noCoral":true,"qrGrantsNothing":true,"static":true,"moneyNeverAnimates":true}
}$json$::jsonb),

('ticket_preview','stub_vendor',1,'zuka','free','vendor', $json${
  "layout":"ticket.stub","palette":"ink","tier_class":"vendor",
  "structure":{"stub":"right","tear":"dashed","notches":true,"hatch":true,"edgeBand":{"label":"VENDOR","rotated":true}},
  "slots":[
    {"id":"tier_name","kind":"text","editable":false,"source":"tier.name","font":"data"},
    {"id":"admit","kind":"text","editable":false,"source":"tier.seats_per_unit","format":"ADMIT {n}"},
    {"id":"title","kind":"text","editable":false,"source":"gathering.title","truncate":"1line-ellipsis"},
    {"id":"meta","kind":"text","editable":false,"source":"gathering.starts_at + gathering.venue_name","font":"data","truncate":"1line-ellipsis"},
    {"id":"price","kind":"text","editable":false,"source":"tier.price_ugx","format":"UGX n,nnn","font":"data","tabular":true,"note":"per stall"},
    {"id":"serial","kind":"text","editable":false,"locked":true,"painter":"preview_serial","font":"data"},
    {"id":"qr","kind":"qr","editable":false,"locked":true,"painter":"deeplink","label":"Open in ZUKA"}
  ],
  "colorSet":["ink0","ink1","ink2","ink5"],
  "depth":{"shadow":"ambient-1","sheen":"linear","texture":"hairline"},
  "locked":["typography","spacing","qr","brandmark","all_slots"],
  "brandLaw":{"noCoral":true,"qrGrantsNothing":true,"static":true,"moneyNeverAnimates":true}
}$json$::jsonb)
ON CONFLICT DO NOTHING;
