// Bramble · GPL-3.0-or-later · adapted for Messenger, see BRAMBLE_NOTICE.md
package org.briarproject.bramble.api.sync;

import java.io.IOException;

public interface SyncRecordWriter {

	void writeAck(Ack a) throws IOException;

	void writeMessage(Message m) throws IOException;

	void writeOffer(Offer o) throws IOException;

	void writeRequest(Request r) throws IOException;

	void writeVersions(Versions v) throws IOException;

	void writePriority(Priority p) throws IOException;

	void flush() throws IOException;

	long getBytesWritten();
}
