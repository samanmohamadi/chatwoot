require 'rails_helper'

describe Telegram::IncomingMessageService do
  before do
    stub_request(:any, /api.telegram.org/).to_return(headers: { content_type: 'application/json' }, body: {}.to_json, status: 200)
    stub_request(:get, 'https://chatwoot-assets.local/sample.png').to_return(
      status: 200,
      body: File.read('spec/assets/sample.png'),
      headers: {}
    )
    stub_request(:get, 'https://chatwoot-assets.local/sample.mov').to_return(
      status: 200,
      body: File.read('spec/assets/sample.mov'),
      headers: {}
    )
    stub_request(:get, 'https://chatwoot-assets.local/sample.mp3').to_return(
      status: 200,
      body: File.read('spec/assets/sample.mp3'),
      headers: {}
    )
    stub_request(:get, 'https://chatwoot-assets.local/sample.ogg').to_return(
      status: 200,
      body: File.read('spec/assets/sample.ogg'),
      headers: {}
    )
    stub_request(:get, 'https://chatwoot-assets.local/sample.pdf').to_return(
      status: 200,
      body: File.read('spec/assets/sample.pdf'),
      headers: {}
    )
  end

  let!(:telegram_channel) { create(:channel_telegram) }
  let!(:message_params) do
    {
      'message_id' => 1,
      'from' => {
        'id' => 23, 'is_bot' => false, 'first_name' => 'Sojan', 'last_name' => 'Jose', 'username' => 'sojan', 'language_code' => 'en'
      },
      'chat' => { 'id' => 23, 'first_name' => 'Sojan', 'last_name' => 'Jose', 'username' => 'sojan', 'type' => 'private' },
      'date' => 1_631_132_077
    }
  end

  def contact_for(source_id = nil)
    source_id ||= message_params.dig('from', 'id')
    ContactInbox.find_by!(inbox: telegram_channel.inbox, source_id: source_id).contact
  end

  describe '#perform' do
    context 'when valid text message params' do
      it 'creates appropriate conversations, message and contacts' do
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => { 'text' => 'test' }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.content).to eq('test')
      end
    end

    context 'when valid caption params' do
      it 'creates appropriate conversations, message and contacts' do
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => { 'caption' => 'test' }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(contact_for.additional_attributes['social_telegram_user_id']).to eq(23)
        expect(contact_for.additional_attributes['social_telegram_user_name']).to eq('sojan')
        expect(telegram_channel.inbox.messages.first.content).to eq('test')
      end
    end

    context 'when group messages' do
      it 'doesnot create conversations, message and contacts' do
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'message_id' => 1,
            'from' => {
              'id' => 23, 'is_bot' => false, 'first_name' => 'Sojan', 'last_name' => 'Jose', 'username' => 'sojan', 'language_code' => 'en'
            },
            'chat' => { 'id' => 23, 'first_name' => 'Sojan', 'last_name' => 'Jose', 'username' => 'sojan', 'type' => 'group' },
            'date' => 1_631_132_077, 'text' => 'test'
          }
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).to eq(0)
      end
    end

    context 'when business connection messages' do
      subject do
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
      end

      let(:business_message_params) { message_params.merge('business_connection_id' => 'eooW3KF5WB5HxTD7T826') }
      let(:params) do
        {
          'update_id' => 2_342_342_343_242,
          'business_message' => { 'text' => 'test' }.deep_merge(business_message_params)
        }.with_indifferent_access
      end

      it 'creates appropriate conversations, message and contacts' do
        subject
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(telegram_channel.inbox.conversations.last.additional_attributes).to include({ 'chat_id' => 23,
                                                                                             'business_connection_id' => 'eooW3KF5WB5HxTD7T826' })
        contact = contact_for
        expect(contact.name).to eq('Sojan Jose')
        expect(contact.additional_attributes['language_code']).to eq('en')
        message = telegram_channel.inbox.messages.first
        expect(message.content).to eq('test')
        expect(message.message_type).to eq('incoming')
        expect(message.sender).to eq(contact)
      end

      context 'when sender is your business account' do
        let(:business_message_params) do
          message_params.merge(
            'business_connection_id' => 'eooW3KF5WB5HxTD7T826',
            'from' => {
              'id' => 42, 'is_bot' => false, 'first_name' => 'John', 'last_name' => 'Doe', 'username' => 'johndoe', 'language_code' => 'en'
            }
          )
        end

        it 'creates appropriate conversations, message and contacts' do
          subject
          expect(telegram_channel.inbox.conversations.count).not_to eq(0)
          expect(telegram_channel.inbox.conversations.last.additional_attributes).to include({ 'chat_id' => 23,
                                                                                               'business_connection_id' => 'eooW3KF5WB5HxTD7T826' })
          contact = contact_for
          expect(contact.name).to eq('Sojan Jose')
          # TODO: The language code is not present when we send the first message to the client.
          # Should we update it when the user replies?
          expect(contact.additional_attributes['language_code']).to be_nil
          message = telegram_channel.inbox.messages.first
          expect(message.content).to eq('test')
          expect(message.message_type).to eq('outgoing')
          expect(message.sender).to be_nil
        end
      end
    end

    context 'when valid audio messages params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.mp3')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'audio' => {
              'file_id' => 'AwADBAADbXXXXXXXXXXXGBdhD2l6_XX',
              'duration' => 243,
              'mime_type' => 'audio/mpeg',
              'file_size' => 3_897_500,
              'title' => 'Test music file'
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(contact_for.additional_attributes['social_telegram_user_id']).to eq(23)
        expect(contact_for.additional_attributes['social_telegram_user_name']).to eq('sojan')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('audio')
      end
    end

    context 'when valid image attachment params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.png')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'photo' => [{
              'file_id' => 'AgACAgUAAxkBAAODYV3aGZlD6vhzKsE2WNmblsr6zKwAAi-tMRvCoeBWNQ1ENVBzJdwBAAMCAANzAAMhBA',
              'file_unique_id' => 'AQADL60xG8Kh4FZ4', 'file_size' => 1883, 'width' => 90, 'height' => 67
            }]
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('image')
      end
    end

    context 'when valid sticker attachment params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.png')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'sticker' => {
              'emoji' => '👍', 'width' => 512, 'height' => 512, 'set_name' => 'a834556273_by_HopSins_1_anim', 'is_animated' => 1,
              'thumb' => {
                'file_id' => 'AAMCAQADGQEAA0dhXpKorj9CiRpNX3QOn7YPZ6XS4AAC4wADcVG-MexptyOf8SbfAQAHbQADIQQ',
                'file_unique_id' => 'AQAD4wADcVG-MXI', 'file_size' => 4690, 'width' => 128, 'height' => 128
              },
              'file_id' => 'CAACAgEAAxkBAANHYV6SqK4_QokaTV90Dp-2D2el0uAAAuMAA3FRvjHsabcjn_Em3yEE',
              'file_unique_id' => 'AgAD4wADcVG-MQ',
              'file_size' => 7340
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('image')
      end
    end

    context 'when valid video messages params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.mov')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'video' => {
              'duration' => 1, 'width' => 720, 'height' => 1280, 'file_name' => 'IMG_2170.MOV', 'mime_type' => 'video/mp4', 'thumb' => {
                'file_id' => 'AAMCBQADGQEAA4ZhXd78Xz6_c6gCzbdIkgGiXJcwwwACqwMAAp3x8Fbhf3EWamgCWAEAB20AAyEE', 'file_unique_id' => 'AQADqwMAAp3x8FZy',
                'file_size' => 11_462, 'width' => 180, 'height' => 320
              }, 'file_id' => 'BAACAgUAAxkBAAOGYV3e_F8-v3OoAs23SJIBolyXMMMAAqsDAAKd8fBW4X9xFmpoAlghBA', 'file_unique_id' => 'AgADqwMAAp3x8FY',
              'file_size' => 291_286
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('video')
      end
    end

    context 'when valid video_note messages params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.mov')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'video_note' => {
              'duration' => 3,
              'length' => 240,
              'thumb' => {
                'file_id' => 'AAMCBQADGQEAA4ZhXd78Xz6_c6gCzbdIkgGiXJcwwwACqwMAAp3x8Fbhf3EWamgCWAEAB20AAyEE',
                'file_unique_id' => 'AQADqwMAAp3x8FZy',
                'file_size' => 11_462,
                'width' => 240,
                'height' => 240
              },
              'file_id' => 'DQACAgUAAxkBAAIBY2FdJlhf8PC2E3IalXSvXWO5m8GBAALJAwACwqHgVhb0truM0uhwIQQ',
              'file_unique_id' => 'AgADyQMAAsKh4FY',
              'file_size' => 132_446
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('video')
      end
    end

    context 'when valid voice attachment params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.ogg')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'voice' => {
              'duration' => 2, 'mime_type' => 'audio/ogg', 'file_id' => 'AwACAgUAAxkBAANjYVwnWF_w8LYTchqVdK9dY7mbwYEAAskDAALCoeBWFvS2u4zS6HAhBA',
              'file_unique_id' => 'AgADyQMAAsKh4FY', 'file_size' => 11_833
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('audio')
      end
    end

    context 'when valid document message params' do
      it 'creates appropriate conversations, message and contacts' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.pdf')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'document' => {
              'file_id' => 'AwADBAADbXXXXXXXXXXXGBdhD2l6_XX',
              'file_name' => 'Screenshot 2021-09-27 at 2.01.14 PM.png',
              'mime_type' => 'application/png',
              'file_size' => 536_392
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        attachment = telegram_channel.inbox.messages.first.attachments.first
        expect(attachment.file_type).to eq('file')
        # Retain the original filename from the payload instead of Telegram's internal download name
        expect(attachment.file.filename.to_s).to eq('Screenshot 2021-09-27 at 2.01.14 PM.png')
      end
    end

    context 'when attachment params have no file_name' do
      it 'falls back to the downloaded file name' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return('https://chatwoot-assets.local/sample.png')
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'photo' => [{
              'file_id' => 'AgACAgUAAxkBAAODYV3aGZlD6vhzKsE2WNmblsr6zKwAAi-tMRvCoeBWNQ1ENVBzJdwBAAMCAANzAAMhBA',
              'file_unique_id' => 'AQADL60xG8Kh4FZ4', 'file_size' => 1883, 'width' => 90, 'height' => 67
            }]
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        attachment = telegram_channel.inbox.messages.first.attachments.first
        expect(attachment.file_type).to eq('image')
        expect(attachment.file.filename.to_s).to eq('sample.png')
      end
    end

    context 'when the API call to get the download path returns an error' do
      it 'saves a visible placeholder and retries in the background' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path).and_return(nil)
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'document' => {
              'file_id' => 'AwADBAADbXXXXXXXXXXXGBdhD2l6_XX',
              'file_name' => 'Screenshot 2021-09-27 at 2.01.14 PM.png',
              'mime_type' => 'application/png',
              'file_size' => 536_392
            }
          }.merge(message_params)
        }.with_indifferent_access

        expect { described_class.new(inbox: telegram_channel.inbox, params: params).perform }.to have_enqueued_job(Telegram::AttachFileJob)
        attachment = telegram_channel.inbox.messages.first.attachments.first
        expect(attachment).to have_attributes(file_type: 'fallback', fallback_title: 'Receiving File (1 MB) from Telegram...')
      end
    end

    context 'when the file is over the 20 MB limit of the cloud server' do
      let(:params) do
        {
          'update_id' => 2_342_342_343_242,
          'message' => { 'video' => { 'file_id' => 'big', 'mime_type' => 'video/mp4', 'file_size' => 50.megabytes } }.merge(message_params)
        }.with_indifferent_access
      end
      let(:attachment) { telegram_channel.inbox.messages.first.attachments.first }

      def receive_message
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
      end

      it 'says so on the message without calling getFile' do
        allow(telegram_channel.inbox.channel).to receive(:get_telegram_file_path)
        expect { receive_message }.not_to have_enqueued_job(Telegram::AttachFileJob)

        expect(attachment).to have_attributes(file_type: 'fallback', meta: {})
        expect(attachment.fallback_title).to include('Video (50 MB)', '20 MB limit')
        expect(telegram_channel.inbox.channel).not_to have_received(:get_telegram_file_path)
        expect(telegram_channel.inbox.messages.template.sole.content).to include('بیشتر از 20 MB')
      end

      context 'when the bot is on our own server' do
        around do |example|
          telegram_channel.update_columns(bot_token: '111:secret') # rubocop:disable Rails/SkipsModelValidations
          telegram_channel.use_local_bot_api!(true)
          with_modified_env(TELEGRAM_API_BASE_URL: 'http://bot-api:8081') { example.run }
        end

        it 'attaches a small file with the message, from the shared folder' do
          Dir.mktmpdir do |dir|
            path = File.join(dir, '111:secret', 'videos', 'file_0.mov')
            FileUtils.mkdir_p(File.dirname(path))
            FileUtils.cp('spec/assets/sample.mov', path)
            stub_request(:get, 'http://bot-api:8081/bot111:secret/getFile?file_id=big')
              .to_return(headers: { content_type: 'application/json' }, body: { result: { file_path: path } }.to_json)
            params[:message][:video][:file_size] = File.size(path)

            with_modified_env(TELEGRAM_FILES_DIR: dir) { receive_message }
          end
          expect(attachment.file_type).to eq('video')
          expect(attachment.meta['telegram_source']).to include('file_id' => 'big', 'type' => 'video')
          expect(attachment.file.filename.to_s).to eq('file_0.mov')
          expect(attachment.file.download).to eq(File.binread('spec/assets/sample.mov'))
        end

        it 'defers the download and does not touch the server while saving the message' do
          expect { receive_message }.to have_enqueued_job(Telegram::AttachFileJob).on_queue('telegram_files')
                                    .and have_enqueued_job(Telegram::AttachLocalAvatarJob)
          expect(attachment.fallback_title).to eq('Receiving Video (50 MB) from Telegram...')
          expect(attachment.meta['telegram_file']).to include('file_id' => 'big', 'type' => 'video')
        end

        it 'writes the text in the language of the account' do
          telegram_channel.account.update!(locale: 'fa')
          receive_message
          expect(attachment.fallback_title).to eq('در حال دریافت ویدیو (50 MB) از تلگرام...')
        end

        it 'defers a file of unknown size' do
          params[:message][:video].delete(:file_size)
          expect { receive_message }.to have_enqueued_job(Telegram::AttachFileJob)
        end

        it 'refuses a file over our own limit, and ignores a blank setting' do
          params[:message][:video][:file_size] = 101.megabytes
          with_modified_env(TELEGRAM_MAX_FILE_SIZE_MB: '') { receive_message }
          expect(attachment.fallback_title).to include('100 MB limit')
        end

        it 'accepts a file of exactly the limit' do
          params[:message][:video][:file_size] = 100.megabytes
          expect { receive_message }.to have_enqueued_job(Telegram::AttachFileJob)
          expect(telegram_channel.inbox.messages.template).to be_empty
        end

        it 'asks the customer once for a smaller file, in Persian whatever the language of the account' do
          telegram_channel.account.update!(locale: 'en')
          params[:message][:video][:file_size] = 101.megabytes
          2.times { receive_message }

          notice = telegram_channel.inbox.messages.template.sole
          expect(notice.content).to eq('حجم فایل شما بیشتر از 100 MB است و دریافت نشد. لطفاً حجم آن را به کمتر از 100 MB کاهش دهید و دوباره بفرستید.')
          expect(SendReplyJob).to have_been_enqueued.with(notice.id)
        end

        it 'keeps the message when the notice fails' do
          params[:message][:video][:file_size] = 101.megabytes
          allow(I18n).to receive(:t).and_call_original
          allow(I18n).to receive(:t).with('conversations.messages.telegram_file.ask_for_smaller', any_args).and_raise(StandardError)
          expect { receive_message }.not_to raise_error
          expect(telegram_channel.inbox.messages.count).to eq(1)
        end

        it 'keeps one message, left for the recovery job, when the download cannot be enqueued' do
          allow(Telegram::AttachFileJob).to receive(:perform_later).and_raise(Redis::CannotConnectError)
          expect { receive_message }.not_to raise_error
          expect(telegram_channel.inbox.messages.count).to eq(1)
          expect(Telegram::IncomingFile.pending).to contain_exactly(attachment)
        end
      end
    end

    context 'when valid location message params' do
      it 'creates appropriate conversations, message and contacts' do
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'location': {
              'latitude': 37.7893768,
              'longitude': -122.3895553
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('location')
      end

      it 'creates appropriate conversations, message and contacts if venue is present' do
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'location': {
              'latitude': 37.7893768,
              'longitude': -122.3895553
            },
            venue: {
              title: 'San Francisco'
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')

        attachment = telegram_channel.inbox.messages.first.attachments.first
        expect(attachment.file_type).to eq('location')
        expect(attachment.coordinates_lat).to eq(37.7893768)
        expect(attachment.coordinates_long).to eq(-122.3895553)
        expect(attachment.fallback_title).to eq('San Francisco')
      end
    end

    context 'when valid callback_query params' do
      it 'creates appropriate conversations, message and contacts' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => {
            'id' => '2342342309929423',
            'from' => {
              'id' => 5_171_248,
              'is_bot' => false,
              'first_name' => 'Sojan',
              'last_name' => 'Jose',
              'username' => 'sojan',
              'language_code' => 'en',
              'is_premium' => true
            },
            'message' => message_params.deep_merge('chat' => { 'id' => 5_171_248 }),
            'chat_instance' => '-89923842384923492',
            'data' => 'Option 1'
          }
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for(5_171_248).name).to eq('Sojan Jose')
        expect(contact_for(5_171_248).additional_attributes['social_telegram_user_id']).to eq(5_171_248)
        expect(telegram_channel.inbox.messages.first.content).to eq('Option 1')
        expect(a_request(:post, %r{/answerCallbackQuery})).not_to have_been_made
      end
    end

    context 'when callback_query params include business_connection_id' do
      it 'creates an incoming message for the customer contact' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => {
            'id' => '2342342309929423',
            'from' => {
              'id' => 23,
              'is_bot' => false,
              'first_name' => 'Sojan',
              'last_name' => 'Jose',
              'username' => 'sojan',
              'language_code' => 'en'
            },
            'message' => message_params.deep_merge(
              'business_connection_id' => 'eooW3KF5WB5HxTD7T826',
              'from' => {
                'id' => 42,
                'is_bot' => false,
                'first_name' => 'John',
                'last_name' => 'Doe',
                'username' => 'johndoe'
              }
            ),
            'chat_instance' => '-89923842384923492',
            'data' => 'Option 1'
          }
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: params).perform

        message = telegram_channel.inbox.messages.first
        contact = contact_for(23)
        expect(message.content).to eq('Option 1')
        expect(message.message_type).to eq('incoming')
        aggregate_failures do
          expect(message.sender).to eq(contact)
          expect(message.conversation.contact).to eq(contact)
          expect(contact.name).to eq('Sojan Jose')
          expect(contact.additional_attributes).to include(
            'social_telegram_user_id' => 23,
            'social_telegram_user_name' => 'sojan',
            'language_code' => 'en'
          )
          expect(message.conversation.additional_attributes).to include(
            'chat_id' => 23,
            'business_connection_id' => 'eooW3KF5WB5HxTD7T826'
          )
        end
      end
    end

    context 'when the business account owner triggers a callback query' do
      it 'creates an outgoing message in the customer conversation' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => {
            'id' => '2342342309929423',
            'from' => {
              'id' => 42,
              'is_bot' => false,
              'first_name' => 'John',
              'last_name' => 'Doe',
              'username' => 'johndoe'
            },
            'message' => message_params.deep_merge(
              'business_connection_id' => 'eooW3KF5WB5HxTD7T826',
              'from' => {
                'id' => 42,
                'is_bot' => false,
                'first_name' => 'John',
                'last_name' => 'Doe',
                'username' => 'johndoe'
              }
            ),
            'chat_instance' => '-89923842384923492',
            'data' => 'Option 1'
          }
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: params).perform

        message = telegram_channel.inbox.messages.first
        expect(message.content).to eq('Option 1')
        expect(message.message_type).to eq('outgoing')
        expect(message.sender).to be_nil
        contact = contact_for(23)
        expect(message.conversation.contact).to eq(contact)
        expect(contact.name).to eq('Sojan Jose')
        expect(contact.additional_attributes['social_telegram_user_name']).to eq('sojan')
      end
    end

    %w[group supergroup].each do |chat_type|
      context "when callback_query comes from a #{chat_type}" do
        it 'does not create a conversation' do
          params = {
            'update_id' => 2_342_342_343_242,
            'callback_query' => {
              'id' => '2342342309929423',
              'from' => {
                'id' => 5_171_248,
                'is_bot' => false,
                'first_name' => 'Sojan',
                'last_name' => 'Jose',
                'username' => 'sojan',
                'language_code' => 'en'
              },
              'message' => message_params.deep_merge('chat' => { 'type' => chat_type }),
              'chat_instance' => '-89923842384923492',
              'data' => 'Option 1'
            }
          }.with_indifferent_access

          expect { described_class.new(inbox: telegram_channel.inbox, params: params).perform }
            .not_to(change { [Conversation.count, Message.count, Contact.count, ContactInbox.count] })
        end
      end
    end

    context 'when callback_query comes from inline mode without a message' do
      it 'does not create a conversation' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => {
            'id' => '2342342309929423',
            'from' => {
              'id' => 5_171_248,
              'is_bot' => false,
              'first_name' => 'Sojan',
              'last_name' => 'Jose',
              'username' => 'sojan',
              'language_code' => 'en'
            },
            'inline_message_id' => 'inline-message-id',
            'chat_instance' => '-89923842384923492',
            'data' => 'Option 1'
          }
        }.with_indifferent_access

        expect { described_class.new(inbox: telegram_channel.inbox, params: params).perform }
          .not_to(change { [Conversation.count, Message.count, Contact.count, ContactInbox.count] })
      end
    end

    context 'when a non-business callback sender does not match the private chat' do
      it 'does not create a conversation' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => {
            'id' => '2342342309929423',
            'from' => {
              'id' => 5_171_248,
              'is_bot' => false,
              'first_name' => 'Sojan',
              'last_name' => 'Jose',
              'username' => 'sojan'
            },
            'message' => message_params,
            'chat_instance' => '-89923842384923492',
            'data' => 'Option 1'
          }
        }.with_indifferent_access

        expect { described_class.new(inbox: telegram_channel.inbox, params: params).perform }
          .not_to(change { [Conversation.count, Message.count, Contact.count, ContactInbox.count] })
      end
    end

    context 'when callback_query has a game payload instead of data' do
      it 'does not create a conversation' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => {
            'id' => '2342342309929423',
            'from' => message_params['from'],
            'message' => message_params,
            'chat_instance' => '-89923842384923492',
            'game_short_name' => 'test-game'
          }
        }.with_indifferent_access

        expect { described_class.new(inbox: telegram_channel.inbox, params: params).perform }
          .not_to(change { [Conversation.count, Message.count, Contact.count, ContactInbox.count] })
      end
    end

    context 'when callback_query is malformed' do
      it 'does not create a conversation' do
        params = {
          'update_id' => 2_342_342_343_242,
          'callback_query' => 'invalid'
        }.with_indifferent_access

        expect { described_class.new(inbox: telegram_channel.inbox, params: params).perform }
          .not_to(change { [Conversation.count, Message.count, Contact.count, ContactInbox.count] })
      end
    end

    context 'when valid contact message params' do
      it 'creates appropriate conversations, message and contacts' do
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => {
            'contact': {
              'phone_number': '+918660944581'
            }
          }.merge(message_params)
        }.with_indifferent_access
        described_class.new(inbox: telegram_channel.inbox, params: params).perform
        expect(telegram_channel.inbox.conversations.count).not_to eq(0)
        expect(contact_for.name).to eq('Sojan Jose')
        expect(telegram_channel.inbox.messages.first.attachments.first.file_type).to eq('contact')
      end
    end

    context 'when lock_to_single_conversation is false' do
      before do
        telegram_channel.inbox.update(lock_to_single_conversation: false)
      end

      it 'creates a new conversation when all previous conversations are resolved' do
        # Create a contact and a resolved conversation
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => { 'text' => 'first message' }.merge(message_params)
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: params).perform

        # Mark the conversation as resolved
        conversation = telegram_channel.inbox.conversations.last
        conversation.update(status: :resolved)

        # Send a new message
        new_params = {
          'update_id' => 2_342_342_343_243,
          'message' => { 'text' => 'second message' }.merge(message_params)
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: new_params).perform

        # Should create a new conversation
        expect(telegram_channel.inbox.conversations.count).to eq(2)
        expect(telegram_channel.inbox.conversations.last.messages.first.content).to eq('second message')
      end

      it 'uses the existing conversation when there is an unresolved conversation' do
        # Create a contact and an unresolved conversation
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => { 'text' => 'first message' }.merge(message_params)
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: params).perform

        # Send a new message
        new_params = {
          'update_id' => 2_342_342_343_243,
          'message' => { 'text' => 'second message' }.merge(message_params)
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: new_params).perform

        # Should use the same conversation
        expect(telegram_channel.inbox.conversations.count).to eq(1)
        expect(telegram_channel.inbox.conversations.last.messages.count).to eq(2)
        expect(telegram_channel.inbox.conversations.last.messages.last.content).to eq('second message')
      end
    end

    context 'when lock_to_single_conversation is true' do
      before do
        telegram_channel.inbox.update(lock_to_single_conversation: true)
      end

      it 'uses the existing conversation even when it is resolved' do
        # Create a contact and a resolved conversation
        params = {
          'update_id' => 2_342_342_343_242,
          'message' => { 'text' => 'first message' }.merge(message_params)
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: params).perform

        # Mark the conversation as resolved
        conversation = telegram_channel.inbox.conversations.last
        conversation.update(status: :resolved)

        # Send a new message
        new_params = {
          'update_id' => 2_342_342_343_243,
          'message' => { 'text' => 'second message' }.merge(message_params)
        }.with_indifferent_access

        described_class.new(inbox: telegram_channel.inbox, params: new_params).perform

        # Should use the same conversation
        expect(telegram_channel.inbox.conversations.count).to eq(1)
        expect(telegram_channel.inbox.conversations.last.messages.count).to eq(2)
        expect(telegram_channel.inbox.conversations.last.messages.last.content).to eq('second message')
      end
    end
  end

  context 'when lock to single conversation is enabled' do
    before do
      # ensure message_params exists in this context and has from.id
      message_params[:from] ||= {}
      message_params[:from][:id] ||= 23
    end

    it 'reopens last conversation if last conversation is resolved' do
      telegram_channel.inbox.update!(lock_to_single_conversation: true)
      contact_inbox = ContactInbox.find_or_create_by(inbox: telegram_channel.inbox, source_id: message_params[:from][:id]) do |ci|
        ci.contact = create(:contact)
      end
      resolved_conversation = create(:conversation, inbox: telegram_channel.inbox, contact_inbox: contact_inbox, status: :resolved)

      params = {
        'update_id' => 2_342_342_343_242,
        'message' => { 'text' => 'test' }.merge(message_params)
      }.with_indifferent_access

      described_class.new(inbox: telegram_channel.inbox, params: params).perform

      expect(telegram_channel.inbox.conversations.count).to eq(1)
      expect(resolved_conversation.reload.messages.last.content).to eq('test')
    end
  end

  context 'when lock to single conversation is disabled' do
    before do
      # ensure message_params exists in this context and has from.id
      message_params[:from] ||= {}
      message_params[:from][:id] ||= 23
    end

    it 'creates new conversation if last conversation is resolved' do
      telegram_channel.inbox.update!(lock_to_single_conversation: false)
      contact_inbox = ContactInbox.find_or_create_by(inbox: telegram_channel.inbox, source_id: message_params[:from][:id]) do |ci|
        ci.contact = create(:contact)
      end
      _resolved_conversation = create(:conversation, inbox: telegram_channel.inbox, contact_inbox: contact_inbox, status: :resolved)

      params = {
        'update_id' => 2_342_342_343_242,
        'message' => { 'text' => 'test' }.merge(message_params)
      }.with_indifferent_access

      described_class.new(inbox: telegram_channel.inbox, params: params).perform

      expect(telegram_channel.inbox.conversations.count).to eq(2)
      expect(telegram_channel.inbox.conversations.last.messages.first.content).to eq('test')
      expect(telegram_channel.inbox.conversations.last.status).to eq('open')
    end

    it 'appends to last conversation if last conversation is not resolved' do
      telegram_channel.inbox.update!(lock_to_single_conversation: false)
      contact_inbox = ContactInbox.find_or_create_by(inbox: telegram_channel.inbox, source_id: message_params[:from][:id]) do |ci|
        ci.contact = create(:contact)
      end
      open_conversation = create(:conversation, inbox: telegram_channel.inbox, contact_inbox: contact_inbox, status: :open)

      params = {
        'update_id' => 2_342_342_343_242,
        'message' => { 'text' => 'test' }.merge(message_params)
      }.with_indifferent_access

      described_class.new(inbox: telegram_channel.inbox, params: params).perform

      expect(telegram_channel.inbox.conversations.count).to eq(1)
      expect(open_conversation.reload.messages.last.content).to eq('test')
    end
  end
end
