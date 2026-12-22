// Bramble · GPL-3.0-or-later · adapted for Messenger, see BRAMBLE_NOTICE.md
package org.briarproject.bramble.api.sync;

public interface MessageFactory {

	Message createMessage(GroupId g, long timestamp, byte[] body);

	Message createMessage(byte[] raw);

	byte[] getRawMessage(Message m);
}
