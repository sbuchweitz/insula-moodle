<?php
// This file is part of Moodle - https://moodle.org/
//
// Moodle is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// Moodle is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with Moodle.  If not, see <https://www.gnu.org/licenses/>.

namespace local_bbbrecordingsync\local;

use mod_bigbluebuttonbn\local\proxy\proxy_base;

/**
 * Asks the BigBlueButton server about recordings, accepting both ways a server says "none of these".
 *
 * recording_proxy::fetch_missing_recordings() only counts a reply as an answer when it has a <recordings>
 * element. BigBlueButton itself always sends one, empty when nothing matches, but some hosted services that
 * speak its API answer "returncode SUCCESS, messageKey noRecordings" without it. Read the module's way, such a
 * server never answers, so its recordings stay in RESET and are queried for ever. Any other reply (none at
 * all, FAILED, something that is not the API's XML) still counts as no answer, so a failed request never
 * hides a recording.
 *
 * Extends proxy_base only to reach its request helper, which signs the call exactly as the module does.
 *
 * @package    local_bbbrecordingsync
 * @copyright  2026 The insula-moodle authors
 * @license    https://www.gnu.org/copyleft/gpl.html GNU GPL v3 or later
 */
class server_check extends proxy_base {
    /** @var int recording ids per request, as the module uses */
    private const PAGE_SIZE = 25;

    /**
     * The recording ids the server gave no answer for.
     *
     * @param string[] $recordingids
     * @return string[] the ids of every request that was not answered
     */
    public static function unanswered(array $recordingids): array {
        $unanswered = [];
        foreach (array_chunk(array_values($recordingids), self::PAGE_SIZE) as $ids) {
            $reply = self::fetch_endpoint_xml('getRecordings', ['recordID' => implode(',', $ids), 'state' => 'any']);
            if (!self::is_answer($reply)) {
                $unanswered = array_merge($unanswered, $ids);
            }
        }
        return $unanswered;
    }

    /**
     * Whether a getRecordings reply is an answer: a list of recordings, or an explicit "there are none".
     *
     * @param mixed $reply what fetch_endpoint_xml() returned: XML, or false/null/true when there was none
     * @return bool
     */
    public static function is_answer($reply): bool {
        if (!$reply instanceof \SimpleXMLElement || (string) $reply->returncode !== 'SUCCESS') {
            return false;
        }
        return isset($reply->recordings) || (string) $reply->messageKey === 'noRecordings';
    }
}
