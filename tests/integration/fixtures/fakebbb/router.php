<?php
// A stand-in BigBlueButton server for the bbb track: just enough of the API
// for Moodle's recording sync. /tmp/mode picks how it answers:
//   standard  BigBlueButton itself: "none of these" has an empty <recordings/>
//   hosted    a hosted service seen in production: "none of these" without it
//   down      every request fails
// Known recordings (one id per line in /tmp/known) are returned in either
// dialect. Every request is appended to /tmp/requests.log; the checksum is
// not checked.
$mode = trim((string) @file_get_contents('/tmp/mode')) ?: 'standard';
$known = array_filter(array_map('trim', @file('/tmp/known') ?: []));
$path = (string) parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
file_put_contents('/tmp/requests.log', basename($path) . ' ' . ($_GET['recordID'] ?? '') . "\n", FILE_APPEND);

if ($mode === 'down') {
    http_response_code(503);
    echo 'Service Unavailable';
    return true;
}
header('Content-Type: text/xml; charset=utf-8');
if (basename($path) !== 'getRecordings') {
    echo '<response><returncode>SUCCESS</returncode><version>2.0</version></response>';
    return true;
}
$asked = array_filter(explode(',', $_GET['recordID'] ?? ''));
$hits = array_values(array_intersect($asked, $known));
if (!$hits) {
    echo $mode === 'hosted'
        ? '<response><returncode>SUCCESS</returncode><messageKey>noRecordings</messageKey>'
            . '<message>no recordings were found on this server</message></response>'
        : '<response><returncode>SUCCESS</returncode><recordings/><messageKey>noRecordings</messageKey>'
            . '<message>There are no recordings for the meeting(s).</message></response>';
    return true;
}
echo '<response><returncode>SUCCESS</returncode><recordings>';
foreach ($hits as $id) {
    $id = htmlspecialchars($id, ENT_XML1);
    echo "<recording><recordID>$id</recordID><meetingID>$id</meetingID><internalMeetingID>$id</internalMeetingID>",
        '<name>Lecture</name><isBreakout>false</isBreakout><published>true</published><state>published</state>',
        '<startTime>1700000000000</startTime><endTime>1700003600000</endTime><participants>3</participants>',
        '<metadata><isBreakout>false</isBreakout></metadata>',
        '<playback><format><type>presentation</type><url>https://bbb.example.test/playback/presentation/2.3/',
        $id, '</url><processingTime>10</processingTime><length>60</length></format></playback></recording>';
}
echo '</recordings></response>';
return true;
