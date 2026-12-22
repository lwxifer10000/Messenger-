// Bramble · GPL-3.0-or-later · adapted for Messenger, see BRAMBLE_NOTICE.md
package org.briarproject.bramble.api.sync;

import org.briarproject.bramble.api.UniqueId;

/**
 * Type-safe wrapper for a byte array that uniquely identifies a
 * {@link Message}.
 */
public class MessageId extends UniqueId {

	/**
	 * Label for hashing messages to calculate their identifiers.
	 */
	public static final String ID_LABEL = "org.briarproject.bramble/MESSAGE_ID";

	/**
	 * Label for hashing blocks of messages.
	 */
	public static final String BLOCK_LABEL =
			"org.briarproject.bramble/MESSAGE_BLOCK";

	public MessageId(byte[] id) {
		super(id);
	}
}
