#include "CatalogAnchor.h"

// A separate source approval. Never synthesize this value from build resources.
static const char digest[] =
#include "approval.json"
;
_Static_assert(sizeof(digest) == 65, "Expected a SHA-256 hex digest");

const char *reviewedCatalogDigest(void) { return digest; }

// Historical preference keys must survive a missing or damaged resource.
static const char exclusions[] =
#include "exclusions.json"
;
const char *persistedExclusionLocations(void) { return exclusions; }
