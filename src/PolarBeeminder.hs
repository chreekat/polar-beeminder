{-# LANGUAGE OverloadedStrings #-}

-- | Judging Polar's nights against a bedtime, as Beeminder datapoints.
module PolarBeeminder
    ( Night (..)
    , parseNights
    , Verdict (..)
    , verdict
    , Datapoint (..)
    , datapoint
    , recent
    , Answer (..)
    , answer
    )
where

import Data.Aeson (FromJSON (..), Value (..), withObject, (.:))
import Data.Aeson.Types (Parser)
import Data.ByteString qualified as B
import Data.Time

-- | One night of sleep as Polar reports it.
data Night = Night
    { wakeDate :: Day
      -- ^ Polar's date for the night: the morning you wake up
    , sleepStart :: ZonedTime
      -- ^ in the UTC offset the watch recorded
    }
    deriving (Show)

instance FromJSON Night where
    parseJSON = withObject "night" $ \o ->
        Night <$> o .: "date" <*> o .: "sleep_start_time"

-- | Parse Polar's list of nights, @{"nights": [...]}@, or a bare array.
parseNights :: Value -> Parser [Night]
parseNights v@(Array _) = parseJSON v
parseNights v = withObject "nights" (.: "nights") v

-- | Whether a night started by the bedtime.
data Verdict = Early | Late
    deriving (Eq, Show)

-- | Judge a night by the local time sleep started where it was recorded. A bedtime from noon on falls on the
-- evening before the wake date; one before noon, after midnight, on the wake date itself.
verdict
    :: TimeOfDay
    -- ^ latest sleep start that counts as early
    -> Night
    -> Verdict
verdict bedtime night
    | zonedTimeToLocalTime night.sleepStart <= cutoff = Early
    | otherwise = Late
    where
        cutoff
            | bedtime >= midday = LocalTime (addDays (-1) night.wakeDate) bedtime
            | otherwise = LocalTime night.wakeDate bedtime

-- | A datapoint for a Beeminder goal.
data Datapoint = Datapoint
    { daystamp :: String
      -- ^ YYYYMMDD
    , value :: Int
    , comment :: String
    , requestId :: String
      -- ^ Beeminder's idempotency key: a resend with the same one updates the datapoint in place
    }
    deriving (Eq, Show)

-- | The datapoint for a night: 1 if early, 0 if late, on the night's wake date, keyed by that date.
datapoint
    :: TimeOfDay
    -- ^ latest sleep start that counts as early
    -> Night
    -> Datapoint
datapoint bedtime night =
    Datapoint
        { daystamp = stamp
        , value = case verdict bedtime night of
            Early -> 1
            Late -> 0
        , comment = "asleep " ++ formatTime defaultTimeLocale "%H:%M" night.sleepStart ++ " (via Polar)"
        , requestId = "polar" ++ stamp
        }
    where
        stamp = formatTime defaultTimeLocale "%Y%m%d" night.wakeDate

-- | The nights whose wake date is at most the given number of days before today.
recent
    :: Day
    -- ^ today
    -> Integer
    -- ^ days to look back
    -> [Night]
    -> [Night]
recent today lookback = filter (\n -> diffDays today n.wakeDate <= lookback)

-- | How Beeminder answered a datapoint post.
data Answer
    = Accepted
    | -- | Beeminder already had this exact datapoint, by its request id
      Duplicate
    | Refused
    deriving (Eq, Show)

-- | Classify Beeminder's answer to a datapoint post.
answer
    :: Int
    -- ^ HTTP status
    -> B.ByteString
    -- ^ response body
    -> Answer
answer status body
    | status >= 200 && status < 300 = Accepted
    | status == 422 && "Duplicate request" `B.isInfixOf` body = Duplicate
    | otherwise = Refused
