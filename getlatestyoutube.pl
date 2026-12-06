#!/usr/bin/perl

use v5.10;
use List::Util qw(shuffle);
use strict;
use warnings;
use open ':std', ':encoding(UTF-8)';
use POSIX qw(isfinite);
use File::Temp qw(tempfile);
use XML::Twig;
use LWP;
use URI;
use HTTP::Date qw(time2str parse_date str2time time2isoz);
use Getopt::Long;


#set command args
my $days = undef;
my $hours = undef;
my $rawdogflag;
my $debugflag;
my $tstampflag;
my $curlflag;
my $days_set = 0;
my $hours_set = 0;
GetOptions(
	'rawdog' => \$rawdogflag,
	'curl|wget' => \$curlflag,
	'debug' => \$debugflag,
	'days=f' => sub { $days_set = 1; $days = $_[1]; },
	'hours=f' => sub { $hours_set = 1; $hours = $_[1]; },
	'tstamp' => \$tstampflag
) or die "Usage: $0 [--days=positive_number | --hours=positive_number]\n";

die "Specify only one of --days or --hours, not both\n"
	if $days_set && $hours_set;
die "Usage: $0 [--days=positive_number | --hours=positive_number]\n"
	if ($days_set && (!isfinite($days) || $days <= 0))
	|| ($hours_set && (!isfinite($hours) || $hours <= 0));

if (!$days_set && !$hours_set){
	$days = 1;
	$days_set = 1;
}

my $currenttime = time;
my $cutoffdate;
if ($days_set){
	$cutoffdate = $currenttime - ($days * 24 * 60 * 60);	# max date to retrieve youtube videos
}
else {
	$cutoffdate = $currenttime - ($hours * 60 * 60);	# max date to retrieve youtube videos
}
if ($debugflag){
	say "DEBUG mode enabled: ALL VIDEOS DUMPED FROM RSS!";
	$cutoffdate = 0;
}

if ($tstampflag){
	say "using ytdl.html last modify time";
	die "ytdl.html not found, rerun program without -tstamp argument" unless -e "ytdl.html";
	my $modtime= (stat("ytdl.html"))[10];
	#say $modtime;
	#say time2str($modtime);
	$cutoffdate = $modtime;
}
my $lct = localtime($currenttime);
my $lcot = localtime($cutoffdate);

foreach my $pattern ('dlist*', 'log*.txt') {
	foreach my $file (glob($pattern)) {
		unlink($file) or warn "WARNING: Could not remove $file: $!";
	}
}

say "begin:\t$lcot";
say "end:\t$lct";
say "range:\t". (($currenttime - $cutoffdate)/(3600*24)) ." days";
say "range:\t". (($currenttime - $cutoffdate)/3600) ." hrs";
say "range:\t". (($currenttime - $cutoffdate)/60)." min";

my $inputfile = "subscription_manager.opml";	# the input opml file from youtube google takeout
unless (-e $inputfile){
	die "YouTube opml input file does not exist!"
}
my $twig = XML::Twig->new(
	pretty_print => 'indented',
	);
$twig->parsefile($inputfile) or die "no input file found";
my $root = $twig->root;

#sprint $root->name . "\n";

# if rawdog option is set, output rawdog compatible file converted from youtube opml file
my $rawdogfh;
if ($rawdogflag){
	open($rawdogfh,'>:encoding(UTF-8)',"rawdog.txt") or die "Can't open rawdog.txt: $!";
}

# parse the opml file to get youtube channel URLs
my ($body, $outline, $outlineurl, @channels, $changetype, %opmltitlehash);
foreach $body ($root->children){
	foreach $outline ($body->children){
			foreach $outlineurl ($outline->children){
					if ($rawdogflag){
							say $rawdogfh "feed 30m ". $outlineurl->att('xmlUrl');
					}
					push @channels, $outlineurl->att('xmlUrl');
					my $t = $outlineurl->att('title');
					my $u = $outlineurl->att('xmlUrl');
					$opmltitlehash{$u} = $t;
				}
		}
}


# download and process each channel's rss file
my $browser = LWP::UserAgent->new;
$browser->timeout(15);  # 15 second connection timeout
$browser->ssl_opts(verify_hostname => 0);  # Handle SSL issues

my ($rssfileurl, $response);
my $max_retries = 3;
my $retry_delay = 2;  # seconds between retries

@channels = shuffle(@channels);

foreach $rssfileurl (@channels) {
	say $opmltitlehash{$rssfileurl};
	#say $rssfileurl;
	
	if ($curlflag){
		my $success = 0;
		my $attempt = 0;
		my $cfh;
		my ($temp_fh, $channel_file) = tempfile('yt-archiver-XXXXXX', DIR => '.', UNLINK => 0);
		close $temp_fh or die "Can't close temporary file $channel_file: $!";
		
		while ($attempt < $max_retries && !$success){
			$attempt++;
			unlink($channel_file) or die "Can't remove temporary file $channel_file: $!" if -e $channel_file;
			my $exit_code = system(
				'curl',
				'--disable',
				'--fail',
				'--location',
				'--silent',
				'--show-error',
				'--insecure',
				'--connect-timeout', '15',
				'--max-time', '15',
				'--globoff',
				'--output', $channel_file,
				'--', $rssfileurl
			);
			
			if ($exit_code == 0){
				if (-e $channel_file && -s $channel_file > 0){
					open $cfh, '<', $channel_file or die "Can't open file $!";
					read $cfh, my $file_content, -s $cfh;
					my $t = XML::Twig->new(
								twig_handlers =>
									{entry => \&entry }
									);
					eval { $t->parse($file_content); };
					undef $file_content;
					close $cfh;
					$success = 1 unless $@;
				}
			}
			
			if (!$success && $attempt < $max_retries){
				say "WARN: Retry $attempt/$max_retries for $opmltitlehash{$rssfileurl} in ${retry_delay}s...";
				sleep($retry_delay);
			}
		}
		
		unlink($channel_file) or warn "WARNING: Could not remove temporary file $channel_file: $!" if -e $channel_file;
		unless ($success){
			say "ERROR: Failed to fetch $opmltitlehash{$rssfileurl} after $max_retries attempts";
		}
	} 
	else {
		my $success = 0;
		my $attempt = 0;
		
		while ($attempt < $max_retries && !$success){
			$attempt++;
			eval {
				$response = $browser->get($rssfileurl);
				
				if ($response->is_success){
					my $t = XML::Twig->new(
								twig_handlers =>
									{entry => \&entry }
									);
					$t->parse($response->content);
					$success = 1;
				}
				else {
					die "HTTP Error: ", $response->status_line;
				}
			};
			
			if (!$success && $attempt < $max_retries){
				my $error = $@ || "Unknown error";
				say "WARN: Retry $attempt/$max_retries for $opmltitlehash{$rssfileurl} in ${retry_delay}s... ($error)";
				sleep($retry_delay);
			}
		}
		
		unless ($success){
			my $error = $@ || "Unknown error";
			say "ERROR: Failed to fetch $opmltitlehash{$rssfileurl} after $max_retries attempts ($error)";
		}
	}


#	my $response = $browser->get($rssfileurl);
#		die "Can't get $rssfileurl -- ", $response->status_line
#		unless $response->is_success;

	#print $response->content;
	


}




# output final youtube-dl input file
open(YTDL, ">:encoding(UTF-8)", "ytdl.txt") or die "Can't open ytdl.txt: $!"; #youtube-dl input file
my %videohash;
my @vidlinks;

foreach (reverse(sort { $videohash{$a}{publishdate} cmp $videohash{$b}{publishdate}} keys %videohash)){
	#reverse sort links by date
	if ($debugflag){
		say YTDL $videohash{$_}{videolink};
	}
	elsif (str2time($videohash{$_}{publishdate}) >= $cutoffdate){
		say YTDL $videohash{$_}{videolink};
	}
}

say "youtube-dl --continue --ignore-errors --no-overwrites -f \"[filesize<200M]\" --batch-file ytdl.txt";

# HTML file output
my $gentime = time2isoz(time);
open(my $outputxml,'>:encoding(UTF-8)', "ytdl.html") or die "Can't open ytdl.html: $!";

say $outputxml '<!DOCTYPE HTML PUBLIC "-//W3C//DTD HTML 4.01 Transitional//EN" "http://www.w3.org/TR/html4/loose.dtd">';
say $outputxml '<html>';
say $outputxml '<head><meta http-equiv="Content-Type" content="text/html; charset=UTF-8"><title>RSS HTML Subscription list generated '.html_escape_text($gentime).'</title></head>';
say $outputxml '<body><center><h1>YT RSS Feeds generated '.html_escape_text($gentime).'</h1>';
say $outputxml "<h3>".localtime."</h3>";
if ($debugflag){
	say $outputxml '<h2 style="color:red;">DEBUG mode enabled: ALL VIDEOS DUMPED FROM RSS</h2><br>';
}
my $counter = 0;
foreach (reverse(sort { $videohash{$a}{publishdate} cmp $videohash{$b}{publishdate}} keys %videohash)){

		my $timestamp = $videohash{$_}{publishdate};
		my $vidlink = safe_url($videohash{$_}{videolink});
		my $vidtitle = $videohash{$_}{title};
		my $thumbnail = safe_url($videohash{$_}{thumbnail});
		my $vidauthor = $videohash{$_}{author};
		my $channellink = safe_url($videohash{$_}{channellink});
		my $viddescription = $videohash{$_}{description};
		my $lts = localtime(str2time($timestamp));

		if (str2time($videohash{$_}{publishdate}) >= $cutoffdate){
			say $outputxml "<table border=1 width=\"90%\">";
			say $outputxml "<tr valign=top>";
			say $outputxml '<td width="500"><h2>[<a href="'.html_escape_attribute($channellink).'">'.html_escape_text($vidauthor).'</a>] - '.html_escape_text($vidtitle).'</h2>';
			say $outputxml html_escape_text($vidlink)."<br><br>";
			say $outputxml "<em>".html_escape_text($timestamp)."</em><br>";
			say $outputxml "<em>".html_escape_text($lts)."</em><br>";
			say $outputxml '<a href="'.html_escape_attribute($vidlink).'"><img src="'.html_escape_attribute($thumbnail).'" alt="'.html_escape_attribute($vidtitle).'"></a><br>';
			say $outputxml "</td>";
			my $safe_description = html_escape_text($viddescription);
			$safe_description =~ s/\n/<br>/g;
			say $outputxml "<td>$safe_description</td></tr></table><br>";
		$counter++;
		}
	}

say $outputxml "<h1>$counter videos</h1>";
say $outputxml "</center></body></html>";

############################################
sub safe_url
	{
	my ($url) = @_;
	return '' unless defined $url && $url =~ m{^https?://}i;
	return $url;
	}

sub html_escape_text
	{
	my ($value) = @_;
	$value = '' unless defined $value;
	$value =~ s/&/&amp;/g;
	$value =~ s/</&lt;/g;
	$value =~ s/>/&gt;/g;
	return $value;
	}

sub html_escape_attribute
	{
	my ($value) = @_;
	$value = html_escape_text($value);
	$value =~ s/"/&quot;/g;
	$value =~ s/'/&#39;/g;
	return $value;
	}

sub child_text
	{
	my ($node, $child) = @_;
	my $c = $node && $node->first_child($child);
	return ($c && $c->text) // '';
	}

sub child_att
	{
	my ($node, $child, $attr) = @_;
	my $c = $node && $node->first_child($child);
	return ($c && $c->att($attr)) // '';
	}

sub entry
	{
	my ($twig, $entry) = @_;
	my $id = $entry->first_child('yt:videoId');
	my $link = $entry->first_child('link');
	my $vidlink = $link && $link->att('href');
	my $published = $entry->first_child('published');
	my $publishdate = $published && $published->text;
	# skip incomplete entries instead of dying on them
	return unless $id && $vidlink && $publishdate;

	my $vidtitle = child_text($entry, 'title');
	my $media_group = $entry->first_child('media:group');
	my $media_thumbnail = child_att($media_group, 'media:thumbnail', 'url');
	my $media_description = child_text($media_group, 'media:description');
	my $author = $entry->first_child('author');
	my $authorname = child_text($author, 'name');
	my $channellink = child_text($author, 'uri');

	$videohash{$id}{publishdate} = $publishdate;
	$videohash{$id}{videolink} = $vidlink;
	$videohash{$id}{title} = $vidtitle;
	$videohash{$id}{thumbnail} = $media_thumbnail;
	$videohash{$id}{author} = $authorname;
	$videohash{$id}{channellink} = $channellink;
	$videohash{$id}{description} = $media_description;
	}

exit;
