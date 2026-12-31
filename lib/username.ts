// Blocked words, encoded so the list isn't readable in the source.
const BLOCKED = atob('ZnVjayxzaGl0LG5pZ2dhLG5pZ2dlcixjdW50LGJpdGNoLGRpY2ssY29jayxwdXNzeSxzbHV0LHdob3JlLHJldGFyZCxmYWc=').split(',')

/** Returns what's wrong with a username, or an empty string if it's fine. */
export function validateUsername(value: string): string {
  if (value.length < 3) return 'At least 3 characters'
  if (value.length > 16) return 'Max 16 characters'
  if (/\s/.test(value)) return 'No spaces allowed'
  if (!/^[a-zA-Z0-9_]+$/.test(value)) return 'Letters, numbers, underscores only'
  const lower = value.toLowerCase()
  if (/^(guest|bot_)/.test(lower) || BLOCKED.some(word => lower.includes(word))) return 'Username not allowed'
  return ''
}
