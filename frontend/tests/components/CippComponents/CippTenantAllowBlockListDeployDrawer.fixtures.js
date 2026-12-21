export const templates = [
  [
    '01 - Sender blocks',
    'Sender',
    'Block',
    'alpha.example, ALPHA.example; shared.example, review.example, mail.example, bad.example',
    true,
  ],
  [
    '02 - Extra blocks',
    'Sender',
    'Block',
    'SHARED.example, review.example; spam.example, fraud.example',
  ],
  [
    '03 - Partner allows',
    'Sender',
    'Allow',
    'REVIEW.example; mail.example; partner.example',
  ],
  [
    '04 - URL blocks',
    'Url',
    'Block',
    'alpha.example, links.example/login, 192.0.2.1',
  ],
  [
    '05 - URL exceptions',
    'Url',
    'Allow',
    'LINKS.example/login; docs.example; DOCS.example',
  ],
].map(([name, listType, listMethod, entries, NoExpiration = false], index) => ({
  GUID: `00000000-0000-4000-8000-00000000000${index}`,
  templateName: `QA - ${name}`,
  listType,
  listMethod,
  entries,
  NoExpiration,
  RemoveAfter: listMethod === 'Allow',
  notes: 'Preview test only',
}))
