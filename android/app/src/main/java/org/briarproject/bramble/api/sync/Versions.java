// Bramble · GPL-3.0-or-later · adapted for Messenger, see BRAMBLE_NOTICE.md
package org.briarproject.bramble.api.sync;

import java.util.List;

/**
 * A record telling the recipient which versions of the sync protocol the
 * sender supports.
 */
public class Versions {

	private final List<Byte> supported;

	public Versions(List<Byte> supported) {
		this.supported = supported;
	}

	public List<Byte> getSupportedVersions() {
		return supported;
	}
}
