require 'rails_helper'

describe Messages::Instagram::Messenger::MessageBuilder do
  subject(:instagram_message_builder) { described_class }

  before do
    stub_request(:post, /graph\.facebook\.com/)
    stub_request(:get, 'https://www.example.com/test.jpeg')
  end

  let!(:account) { create(:account) }
  let!(:instagram_messenger_channel) { create(:channel_instagram_fb_page, account: account, instagram_id: 'chatwoot-app-user-id-1') }
  let!(:instagram_messenger_inbox) { create(:inbox, channel: instagram_messenger_channel, account: account, greeting_enabled: false) }
  let!(:dm_params) { build(:instagram_message_create_event).with_indifferent_access }
  let!(:story_mention_params) { build(:instagram_story_mention_event).with_indifferent_access }
  let!(:shared_reel_params) { build(:instagram_shared_reel_event).with_indifferent_access }
  let!(:instagram_story_reply_event) { build(:instagram_story_reply_event).with_indifferent_access }
  let!(:instagram_message_reply_event) { build(:instagram_message_reply_event).with_indifferent_access }
  let(:fb_object) { double }

  describe '#perform' do
    it 'creates contact and message for the facebook inbox' do
      messaging = dm_params[:entry][0]['messaging'][0]
      sender_id = messaging['sender']['id']

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_return(
        {
          name: 'Jane',
          id: sender_id,
          account_id: instagram_messenger_inbox.account_id,
          profile_pic: 'https://chatwoot-assets.local/sample.png'
        }.with_indifferent_access
      )

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(messaging, instagram_messenger_inbox).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.count).to be 1
      expect(instagram_messenger_inbox.messages.count).to be 1

      contact = instagram_messenger_channel.inbox.contacts.first
      message = instagram_messenger_channel.inbox.messages.first

      expect(contact.name).to eq('Jane Dae')
      expect(message.content).to eq('This is the first message from the customer')
    end

    it 'discard echo message already sent by chatwoot' do
      messaging = dm_params[:entry][0]['messaging'][0]
      sender_id = messaging['sender']['id']
      contact = create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      conversation = create(:conversation, account_id: account.id, inbox_id: instagram_messenger_inbox.id, contact_id: contact.id,
                                           additional_attributes: { type: 'instagram_direct_message', conversation_language: 'en' })
      create(:message, account_id: account.id, inbox_id: instagram_messenger_inbox.id, conversation_id: conversation.id, message_type: 'outgoing',
                       source_id: 'message-id-1')

      expect(instagram_messenger_inbox.conversations.count).to be 1
      expect(instagram_messenger_inbox.messages.count).to be 1

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_return(
        {
          name: 'Jane',
          id: sender_id,
          account_id: instagram_messenger_inbox.account_id,
          profile_pic: 'https://chatwoot-assets.local/sample.png'
        }.with_indifferent_access
      )
      described_class.new(messaging, instagram_messenger_inbox, outgoing_echo: true).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.count).to be 1
      expect(instagram_messenger_inbox.messages.count).to be 1
    end

    context 'when the echo uses the webhook id format of a reply sent by chatwoot' do
      # Real pair returned by Meta for one message: Send API response, then the webhook echo.
      let(:send_api_id) do
        'aWdfZAG1faXRlbToxOklHTWVzc2FnZAUlEOjE3ODQxNDU4MTg3NDIxODQxOjM0MDI4MjM2Njg0MTcxMDMwMTI0NDI3NjI1OTMwOTI5OTU5NjkzNToz' \
          'MzE1NDczOTMxNjA0NzY3ODEwMTk1NjA4OTEwNDgyNjM2OAZDZD'
      end
      let(:webhook_id) do
        'bmV3X2lnX2RtX2l0ZAW06MTpJR01lc3NhZA2VJRDoxNzg0MTQ1ODE4NzQyMTg0MTozNDAyODIzNjY4NDE3MTAzMDEyNDQyNzYyNTkzMDkyOTk1OTY5' \
          'MzU6MzMxNTQ3MzkzMTYwNDc2NzgxMDE5NTYwODkxMDQ4MjYzNjgZD'
      end
      let(:another_send_api_id) do
        'aWdfZAG1faXRlbToxOklHTWVzc2FnZAUlEOjE3ODQxNDU4MTg3NDIxODQxOjM0MDI4MjM2Njg0MTcxMDMwMTI0NDI3NjI1OTMwOTI5OTU5NjkzNToz' \
          'MzE1NDc2MzY1NDE2MzYwMzAxOTgxOTg0MjUzMTIyOTY5NgZDZD'
      end
      let(:messaging) do
        dm_params[:entry][0]['messaging'][0].tap { |event| event['message']['mid'] = webhook_id }
      end
      let(:conversation) do
        sender_id = messaging['sender']['id']
        contact = create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
        # An echo carries the contact as the recipient.
        messaging['recipient'] = { 'id' => sender_id }
        create(:conversation, account_id: account.id, inbox_id: instagram_messenger_inbox.id, contact_id: contact.id,
                              additional_attributes: { type: 'instagram_direct_message' })
      end

      it 'keeps the single reply and marks it delivered' do
        reply = create(:message, account_id: account.id, inbox_id: instagram_messenger_inbox.id, conversation_id: conversation.id,
                                 message_type: 'outgoing', source_id: send_api_id, status: :sent)

        2.times { described_class.new(messaging, instagram_messenger_inbox, outgoing_echo: true).perform }

        expect(instagram_messenger_inbox.messages.count).to eq(1)
        expect(reply.reload).to have_attributes(source_id: send_api_id, status: 'delivered')
      end

      it 'does not move a read reply back to delivered' do
        reply = create(:message, account_id: account.id, inbox_id: instagram_messenger_inbox.id, conversation_id: conversation.id,
                                 message_type: 'outgoing', source_id: send_api_id, status: :read)

        described_class.new(messaging, instagram_messenger_inbox, outgoing_echo: true).perform

        expect(reply.reload.status).to eq('read')
      end

      it 'links a customer reply to the message it answers' do
        reply = create(:message, account_id: account.id, inbox_id: instagram_messenger_inbox.id, conversation_id: conversation.id,
                                 message_type: 'outgoing', source_id: send_api_id)
        messaging['message'] = { 'mid' => 'customer-message', 'text' => 'yes', 'reply_to' => { 'mid' => webhook_id } }

        described_class.new(messaging, instagram_messenger_inbox).perform

        expect(instagram_messenger_inbox.messages.incoming.last.content_attributes['in_reply_to']).to eq(reply.id)
      end

      it 'still records a reply sent from the Instagram app' do
        create(:message, account_id: account.id, inbox_id: instagram_messenger_inbox.id, conversation_id: conversation.id,
                         message_type: 'outgoing', source_id: another_send_api_id)

        described_class.new(messaging, instagram_messenger_inbox, outgoing_echo: true).perform

        expect(instagram_messenger_inbox.messages.count).to eq(2)
        expect(instagram_messenger_inbox.messages.last.content_attributes['external_echo']).to be(true)
      end
    end

    it 'keeps a reel page link without downloading the web page' do
      messaging = shared_reel_params[:entry][0]['messaging'][0]
      messaging['message']['attachments'][0]['payload']['url'] = 'https://www.instagram.com/reel/Dg7pngVo4TB/'
      page_request = stub_request(:get, 'https://www.instagram.com/reel/Dg7pngVo4TB/')
      create_instagram_contact_for_sender(messaging['sender']['id'], instagram_messenger_inbox)

      described_class.new(messaging, instagram_messenger_inbox).perform

      attachment = instagram_messenger_inbox.messages.first.attachments.first
      expect(page_request).not_to have_been_requested
      expect(attachment.file).not_to be_attached
      expect(attachment.push_event_data).to include(file_type: 'ig_reel', data_url: 'https://www.instagram.com/reel/Dg7pngVo4TB/')
    end

    it 'keeps a shared reel caption and sends it with the attachment' do
      messaging = shared_reel_params[:entry][0]['messaging'][0]
      messaging['message']['attachments'][0]['payload']['url'] = 'https://www.instagram.com/reel/Dg7pngVo4TB/'
      messaging['message']['attachments'][0]['payload']['title'] = "  How to get monetized fast #youtube  \n"
      create_instagram_contact_for_sender(messaging['sender']['id'], instagram_messenger_inbox)

      described_class.new(messaging, instagram_messenger_inbox).perform

      attachment = instagram_messenger_inbox.messages.first.attachments.first
      expect(attachment.meta).to eq('caption' => 'How to get monetized fast #youtube')
      expect(attachment.push_event_data).to include(file_type: 'ig_reel', caption: 'How to get monetized fast #youtube')
    end

    it 'drops NUL characters and caps a long caption' do
      messaging = shared_reel_params[:entry][0]['messaging'][0]
      messaging['message']['attachments'][0]['payload']['url'] = 'https://www.instagram.com/reel/Dg7pngVo4TB/'
      messaging['message']['attachments'][0]['payload']['title'] = "First\u0000second #{'x' * 3000}"
      create_instagram_contact_for_sender(messaging['sender']['id'], instagram_messenger_inbox)

      described_class.new(messaging, instagram_messenger_inbox).perform

      caption = instagram_messenger_inbox.messages.first.attachments.first.meta['caption']
      expect(caption).to start_with('Firstsecond ')
      expect(caption.length).to eq(2000)
    end

    it 'still saves a reel whose payload is not a hash' do
      messaging = shared_reel_params[:entry][0]['messaging'][0]
      messaging['message']['attachments'][0]['payload'] = ''
      create_instagram_contact_for_sender(messaging['sender']['id'], instagram_messenger_inbox)

      described_class.new(messaging, instagram_messenger_inbox).perform

      attachment = instagram_messenger_inbox.messages.first.attachments.first
      expect(attachment.file_type).to eq('ig_reel')
      expect(attachment.meta).to be_blank
    end

    it 'sends no caption for a reel without a title' do
      messaging = shared_reel_params[:entry][0]['messaging'][0]
      messaging['message']['attachments'][0]['payload']['url'] = 'https://www.instagram.com/reel/Dg7pngVo4TB/'
      messaging['message']['attachments'][0]['payload'].delete('title')
      create_instagram_contact_for_sender(messaging['sender']['id'], instagram_messenger_inbox)

      described_class.new(messaging, instagram_messenger_inbox).perform

      expect(instagram_messenger_inbox.messages.first.attachments.first.push_event_data).not_to have_key(:caption)
    end

    it 'creates message for shared reel' do
      messaging = shared_reel_params[:entry][0]['messaging'][0]
      sender_id = messaging['sender']['id']

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_return(
        {
          name: 'Jane',
          id: sender_id,
          account_id: instagram_messenger_inbox.account_id,
          profile_pic: 'https://chatwoot-assets.local/sample.png'
        }.with_indifferent_access
      )

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(messaging, instagram_messenger_inbox).perform

      message = instagram_messenger_channel.inbox.messages.first
      expect(message.attachments.first.file_type).to eq('ig_reel')
      expect(message.attachments.first.external_url).to eq(
        shared_reel_params[:entry][0]['messaging'][0]['message']['attachments'][0]['payload']['url']
      )
      expect(message.attachments.first.file).to be_attached
    end

    it 'creates message with for reply with story id' do
      messaging = instagram_story_reply_event[:entry][0]['messaging'][0]
      sender_id = messaging['sender']['id']
      story_url = messaging['message']['reply_to']['story']['url']

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_return(
        {
          name: 'Jane',
          id: sender_id,
          account_id: instagram_messenger_inbox.account_id,
          profile_pic: 'https://chatwoot-assets.local/sample.png'
        }.with_indifferent_access
      )
      stub_request(:get, story_url)
        .to_return(status: 200, body: 'image_data', headers: { 'Content-Type' => 'image/png' })

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(messaging, instagram_messenger_inbox).perform

      message = instagram_messenger_channel.inbox.messages.first

      expect(message.content).to eq('This is the story reply')
      expect(message.content_attributes[:story_sender]).to eq(instagram_messenger_inbox.channel.instagram_id)
      expect(message.content_attributes[:story_id]).to eq('chatwoot-app-user-id-1')
      expect(message.content_attributes[:story_url]).to eq(story_url)
      expect(message.content_attributes[:image_type]).to eq('ig_story_reply')
      expect(message.attachments.first.file_type).to eq('ig_story')
      expect(message.attachments.first.external_url).to eq(story_url)
    end

    it 'creates message with for reply with mid' do
      # create first message to ensure reply to is valid
      first_message_data = dm_params[:entry][0]['messaging'][0]
      sender_id = first_message_data['sender']['id']

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_return(
        {
          name: 'Jane',
          id: sender_id,
          account_id: instagram_messenger_inbox.account_id,
          profile_pic: 'https://chatwoot-assets.local/sample.png'
        }.with_indifferent_access
      )

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(first_message_data, instagram_messenger_inbox).perform

      # create the second message with the reply to mid set, ensure same sender_id
      messaging = instagram_message_reply_event[:entry][0]['messaging'][0]
      messaging['sender']['id'] = sender_id  # Use the same sender_id
      described_class.new(messaging, instagram_messenger_inbox).perform
      first_message = instagram_messenger_channel.inbox.messages.first
      message = instagram_messenger_channel.inbox.messages.last

      expect(message.content).to eq('This is message with replyto mid')
      expect(message.content_attributes[:in_reply_to_external_id]).to eq(first_message.source_id)
      expect(message.content_attributes[:in_reply_to]).to eq(first_message.id)
    end

    it 'raises exception on deleted story' do
      messaging = story_mention_params[:entry][0][:messaging][0]
      sender_id = messaging['sender']['id']

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_raise(Koala::Facebook::ClientError.new(
                                                           190,
                                                           'This Message has been deleted by the user or the business.'
                                                         ))

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(messaging, instagram_messenger_inbox, outgoing_echo: false).perform

      instagram_messenger_inbox.reload

      # we would have contact created, message created but the empty message because the story mention has been deleted later
      # As they show it in instagram that this story is no longer available
      # and external attachments link would be reachable
      expect(instagram_messenger_inbox.conversations.count).to be 1
      expect(instagram_messenger_inbox.messages.count).to be 1

      contact = instagram_messenger_channel.inbox.contacts.first
      message = instagram_messenger_channel.inbox.messages.first

      expect(contact.name).to eq('Jane Dae')
      expect(message.content).to eq('This story is no longer available.')
      expect(message.attachments.count).to eq(0)
    end

    it 'does not create message for unsupported file type' do
      # create a message with unsupported file type
      story_mention_params[:entry][0][:messaging][0]['message']['attachments'][0]['type'] = 'unsupported_type'
      messaging = story_mention_params[:entry][0][:messaging][0]
      sender_id = messaging['sender']['id']

      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
      allow(fb_object).to receive(:get_object).and_return(
        {
          name: 'Jane',
          id: sender_id,
          account_id: instagram_messenger_inbox.account_id,
          profile_pic: 'https://chatwoot-assets.local/sample.png'
        }.with_indifferent_access
      )

      contact = create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      create(:conversation, account_id: account.id, inbox_id: instagram_messenger_inbox.id, contact_id: contact.id,
                            additional_attributes: { type: 'instagram_direct_message', conversation_language: 'en' })
      described_class.new(messaging, instagram_messenger_inbox, outgoing_echo: false).perform

      instagram_messenger_inbox.reload

      # Conversation should exist but no new message should be created
      expect(instagram_messenger_inbox.conversations.count).to be 1
      expect(instagram_messenger_inbox.messages.count).to be 0

      contact = instagram_messenger_channel.inbox.contacts.first
      expect(contact.name).to eq('Jane Dae')
    end
  end

  context 'when lock to single conversation is disabled' do
    before do
      instagram_messenger_inbox.update!(lock_to_single_conversation: false)
      stub_request(:get, /graph.facebook.com/)
    end

    it 'creates a new conversation if existing conversation is not present' do
      inital_count = Conversation.count
      message = dm_params[:entry][0]['messaging'][0]
      sender_id = message['sender']['id']

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(message, instagram_messenger_inbox).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.count).to eq(1)
      expect(Conversation.count).to eq(inital_count + 1)
    end

    it 'will not create a new conversation if last conversation is not resolved' do
      message = dm_params[:entry][0]['messaging'][0]
      sender_id = message['sender']['id']
      contact = create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)

      existing_conversation = create(
        :conversation,
        account_id: account.id,
        inbox_id: instagram_messenger_inbox.id,
        contact_id: contact.id,
        status: :open,
        additional_attributes: { type: 'instagram_direct_message', conversation_language: 'en' }
      )

      described_class.new(message, instagram_messenger_inbox).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.last.id).to eq(existing_conversation.id)
    end

    it 'creates a new conversation if last conversation is resolved' do
      message = dm_params[:entry][0]['messaging'][0]
      sender_id = message['sender']['id']
      contact = create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)

      existing_conversation = create(
        :conversation,
        account_id: account.id,
        inbox_id: instagram_messenger_inbox.id,
        contact_id: contact.id,
        status: :resolved,
        additional_attributes: { type: 'instagram_direct_message', conversation_language: 'en' }
      )

      inital_count = Conversation.count
      described_class.new(message, instagram_messenger_inbox).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.last.id).not_to eq(existing_conversation.id)
      expect(Conversation.count).to eq(inital_count + 1)
    end
  end

  context 'when lock to single conversation is enabled' do
    before do
      instagram_messenger_inbox.update!(lock_to_single_conversation: true)
      stub_request(:get, /graph.facebook.com/)
    end

    it 'creates a new conversation if existing conversation is not present' do
      inital_count = Conversation.count
      message = dm_params[:entry][0]['messaging'][0]
      sender_id = message['sender']['id']

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(message, instagram_messenger_inbox).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.count).to eq(1)
      expect(Conversation.count).to eq(inital_count + 1)
    end

    it 'reopens last conversation if last conversation is resolved' do
      message = dm_params[:entry][0]['messaging'][0]
      sender_id = message['sender']['id']
      contact = create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)

      existing_conversation = create(
        :conversation,
        account_id: account.id,
        inbox_id: instagram_messenger_inbox.id,
        contact_id: contact.id,
        status: :resolved,
        additional_attributes: { type: 'instagram_direct_message', conversation_language: 'en' }
      )

      inital_count = Conversation.count

      described_class.new(message, instagram_messenger_inbox).perform

      instagram_messenger_inbox.reload

      expect(instagram_messenger_inbox.conversations.last.id).to eq(existing_conversation.id)
      expect(Conversation.count).to eq(inital_count)
    end
  end

  describe '#fetch_story_link' do
    before do
      allow(Koala::Facebook::API).to receive(:new).and_return(fb_object)
    end

    let(:story_data) do
      {
        'story' => {
          'mention' => {
            'link' => 'https://example.com/story-link',
            'id' => '18094414321535710'
          }
        },
        'from' => {
          'username' => 'instagram_user',
          'id' => '2450757355263608'
        },
        'id' => 'story-source-id-123'
      }.with_indifferent_access
    end

    it 'saves story information when story mention is processed' do
      allow(fb_object).to receive(:get_object).and_return(story_data)

      messaging = story_mention_params[:entry][0][:messaging][0]
      sender_id = messaging['sender']['id']

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      builder = described_class.new(messaging, instagram_messenger_inbox)
      builder.perform

      message = instagram_messenger_inbox.messages.first

      expect(message.content).to include('instagram_user')
      expect(message.attachments.count).to eq(1)
      expect(message.content_attributes[:story_sender]).to eq('instagram_user')
      expect(message.content_attributes[:story_id]).to eq('18094414321535710')
      expect(message.content_attributes[:image_type]).to eq('story_mention')
    end

    it 'handles story mentions specifically in the Instagram builder' do
      messaging = story_mention_params[:entry][0][:messaging][0]
      sender_id = messaging['sender']['id']

      # First allow contact info fetch
      allow(fb_object).to receive(:get_object).and_return({
        name: 'Jane',
        id: sender_id
      }.with_indifferent_access)

      # Then allow story data fetch
      allow(fb_object).to receive(:get_object).with(anything, fields: %w[story from])
                                              .and_return(story_data)

      create_instagram_contact_for_sender(sender_id, instagram_messenger_inbox)
      described_class.new(messaging, instagram_messenger_inbox).perform

      message = instagram_messenger_inbox.messages.first

      expect(message.content_attributes[:story_sender]).to eq('instagram_user')
      expect(message.content_attributes[:image_type]).to eq('story_mention')
    end
  end
end
