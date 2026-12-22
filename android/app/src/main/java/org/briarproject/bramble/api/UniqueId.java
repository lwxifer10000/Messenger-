// Bramble · GPL-3.0-or-later · adapted for Messenger, see BRAMBLE_NOTICE.md
package org.briarproject.bramble.api;

public class UniqueId extends Bytes {

	/**
	 * The length of a unique identifier in bytes.
	 */
	public static final int LENGTH = 32;

	public UniqueId(byte[] id) {
		super(id);
		if (id.length != LENGTH) throw new IllegalArgumentException();
	}
}
